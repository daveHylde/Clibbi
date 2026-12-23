package track

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

var _ tracker.Tracker = (*Client)(nil)

// Client is one queue's issues on Track.
type Client struct {
	board Board
	token string
	http  *http.Client
}

// New is b's issues, read with token. It talks https to b.Host alone:
// redirects are not followed. transport nil is the default one.
func New(b Board, token string, transport http.RoundTripper) *Client {
	return &Client{board: b, token: token, http: &http.Client{
		Transport:     transport,
		Timeout:       30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
}

// redact keeps the token out of text that came from elsewhere.
func (c *Client) redact(s string) string { return strings.ReplaceAll(s, c.token, "[token]") }

var errNotFound = errors.New("not found")

// call asks Track for path, sending in as JSON when not nil and reading the
// answer into out.
func (c *Client) call(ctx context.Context, method, path string, query url.Values, in, out any) error {
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	u := url.URL{Scheme: "https", Host: c.board.Host, Path: path, RawQuery: query.Encode()}
	req, err := http.NewRequestWithContext(ctx, method, u.String(), body)
	if err != nil {
		return errors.New(c.redact(err.Error()))
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Accept", "application/json")
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	res, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("cannot reach Track at %s: %s", c.board.Host, c.redact(err.Error()))
	}
	defer res.Body.Close()
	switch s := res.StatusCode; {
	case s == http.StatusUnauthorized || s == http.StatusForbidden:
		return fmt.Errorf("Track at %s rejected the token (%s); run %s to save a new one", c.board.Host, res.Status, command)
	case s == http.StatusNotFound:
		return errNotFound
	case s >= 300 && s < 400:
		return fmt.Errorf("Track at %s answered %s; redirects are not followed", c.board.Host, res.Status)
	case s >= 300:
		b, _ := io.ReadAll(io.LimitReader(res.Body, 2000))
		return fmt.Errorf("Track at %s answered %s: %s", c.board.Host, res.Status, c.redact(strings.TrimSpace(string(b))))
	}
	if err := json.NewDecoder(res.Body).Decode(out); err != nil {
		return fmt.Errorf("cannot read the answer of Track at %s: %s", c.board.Host, c.redact(err.Error()))
	}
	return nil
}

// view is an issue as Track answers it.
type view struct {
	Key, Title, Status, Priority, Parent string
	Assignee                             string
	Labels                               []string
	Updated                              time.Time
	Links                                []link
}

type link struct{ Type, Direction, Key, Status string }

// closed reports whether an issue with this status is over. A status the
// tracker package does not know counts as open.
func closed(status string) bool {
	s, _ := tracker.ParseStatus(status)
	return s == tracker.Done || s == tracker.WontDo
}

func (c *Client) issue(v view) tracker.Issue {
	i := tracker.Issue{
		Ref: tracker.Ref(v.Key), Title: v.Title, Open: !closed(v.Status), Status: tracker.Backlog,
		URL:    "https://" + c.board.Host + "/issues/" + url.PathEscape(v.Key),
		Labels: append([]string{}, v.Labels...), Parent: tracker.Ref(v.Parent),
		Blockers: []tracker.Ref{}, Updated: v.Updated, Assignee: v.Assignee,
	}
	if s, ok := tracker.ParseStatus(v.Status); ok {
		i.Status = s
	}
	i.Priority, _ = tracker.ParsePriority(v.Priority)
	return i
}

// blockers are the open issues blocking the one with these links: a blocks link
// that comes in. A direction other than in and out is an error: "no blockers"
// would let work start too early.
func blockers(links []link) ([]tracker.Ref, error) {
	out := []tracker.Ref{}
	for _, l := range links {
		if l.Type != "blocks" {
			continue
		}
		if l.Direction != "in" && l.Direction != "out" {
			return nil, fmt.Errorf("cannot tell the blockers: unknown link direction %q", l.Direction)
		}
		if l.Direction == "in" && !closed(l.Status) {
			out = append(out, tracker.Ref(l.Key))
		}
	}
	return out, nil
}

// key is ref as a Track key; a GitHub number is not one.
func key(ref tracker.Ref) (string, error) {
	if _, number := ref.Number(); number {
		return "", fmt.Errorf("%s is a GitHub number, and this repo keeps its issues on Track (keys like ABC-22)", ref)
	}
	return string(ref), nil
}

// one reads or, with in not nil, changes the issue ref.
func (c *Client) one(ctx context.Context, method string, ref tracker.Ref, query url.Values, in, out any) error {
	k, err := key(ref)
	if err != nil {
		return err
	}
	err = c.call(ctx, method, "/api/issues/"+k, query, in, out)
	if errors.Is(err, errNotFound) {
		return fmt.Errorf("no issue %s on %s", ref, c.board.Host)
	}
	return err
}

func (c *Client) read(ctx context.Context, ref tracker.Ref) (view, error) {
	var v view
	err := c.one(ctx, http.MethodGet, ref, url.Values{"include": {"links"}}, nil, &v)
	return v, err
}

// Queue is the key prefix of the queue's issues.
func (c *Client) Queue() string { return c.board.Queue }

// Show implements tracker.Tracker.
func (c *Client) Show(ctx context.Context, ref tracker.Ref) (tracker.Issue, string, error) {
	v, err := c.read(ctx, ref)
	if err != nil {
		return tracker.Issue{}, "", err
	}
	i := c.issue(v)
	i.Blockers, err = blockers(v.Links)
	if err != nil {
		return tracker.Issue{}, "", err
	}
	return i, "", nil
}

// search calls each with the queue's issues that query picks, newest update
// first, page by page until each says false or there are no more.
func (c *Client) search(ctx context.Context, query url.Values, each func(view) bool) error {
	query.Set("queue", c.board.Queue)
	query.Set("fields", "key,title,status,assignee,priority,labels,parent,updated")
	query.Set("limit", "100")
	for {
		var page struct {
			Items      []view
			NextCursor string
		}
		if err := c.call(ctx, http.MethodGet, "/api/issues", query, nil, &page); err != nil {
			if errors.Is(err, errNotFound) {
				return fmt.Errorf("no issue list on %s", c.board.Host)
			}
			return err
		}
		for _, v := range page.Items {
			if !each(v) {
				return nil
			}
		}
		if page.NextCursor == "" {
			return nil
		}
		query.Set("cursor", page.NextCursor)
	}
}

// atOnce is how many issues' links are read at the same time.
const atOnce = 8

// List implements tracker.Tracker: every open issue of the queue, newest update
// first. The list does not carry links, so each issue's blockers are a call.
func (c *Client) List(ctx context.Context, label string) ([]tracker.Issue, string, error) {
	query := url.Values{"open": {"true"}}
	if label != "" {
		query.Set("label", label)
	}
	out := []tracker.Issue{}
	if err := c.search(ctx, query, func(v view) bool {
		out = append(out, c.issue(v))
		return true
	}); err != nil {
		return nil, "", err
	}
	refs := make([]tracker.Ref, len(out))
	for n := range out {
		refs[n] = out[n].Ref
	}
	blockers, err := c.blockersOf(ctx, refs)
	if err != nil {
		return nil, "", err
	}
	for n := range out {
		out[n].Blockers = blockers[n]
	}
	return out, "", nil
}

// blockersOf are each of refs' open blockers, a call apiece.
func (c *Client) blockersOf(ctx context.Context, refs []tracker.Ref) ([][]tracker.Ref, error) {
	out, errs := make([][]tracker.Ref, len(refs)), make([]error, len(refs))
	slots := make(chan struct{}, atOnce)
	var wg sync.WaitGroup
	for n := range refs {
		wg.Add(1)
		slots <- struct{}{}
		go func() {
			defer func() { <-slots; wg.Done() }()
			i, _, err := c.Show(ctx, refs[n])
			out[n], errs[n] = i.Blockers, err
		}()
	}
	wg.Wait()
	if i := slices.IndexFunc(errs, func(err error) bool { return err != nil }); i >= 0 {
		return nil, errs[i]
	}
	return out, nil
}

// closedFor is how long after its last update a closed issue still counts.
const closedFor = 90 * 24 * time.Hour

// Recent is what progress and nesting are counted from, as Track has no query
// for an issue's children: all open issues of the queue, and the closed ones
// updated in the 90 days before now. Blockers are left empty.
func (c *Client) Recent(ctx context.Context, now time.Time) ([]tracker.Issue, error) {
	out := []tracker.Issue{}
	for _, open := range []string{"true", "false"} {
		if err := c.search(ctx, url.Values{"open": {open}}, func(v view) bool {
			if open == "false" && v.Updated.Before(now.Add(-closedFor)) {
				return false
			}
			out = append(out, c.issue(v))
			return true
		}); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// patch changes the fields of ref that are in fields.
func (c *Client) patch(ctx context.Context, ref tracker.Ref, fields map[string]any) error {
	var ignored struct{}
	return c.one(ctx, http.MethodPatch, ref, nil, fields, &ignored)
}

// SetStatus implements tracker.Tracker.
func (c *Client) SetStatus(ctx context.Context, ref tracker.Ref, s tracker.Status) error {
	return c.patch(ctx, ref, map[string]any{"status": s})
}

// SetPriority implements tracker.Tracker.
func (c *Client) SetPriority(ctx context.Context, ref tracker.Ref, p tracker.Priority) error {
	if p == "" {
		return errors.New("Track has no priority none; set critical, high, medium or low")
	}
	return c.patch(ctx, ref, map[string]any{"priority": p})
}

// AddLabel implements tracker.Tracker.
func (c *Client) AddLabel(ctx context.Context, ref tracker.Ref, label string) error {
	return c.editLabels(ctx, ref, label, true)
}

// RemoveLabel implements tracker.Tracker.
func (c *Client) RemoveLabel(ctx context.Context, ref tracker.Ref, label string) error {
	return c.editLabels(ctx, ref, label, false)
}

// editLabels writes ref's labels with label among them or not: Track takes the
// whole list. Nothing is written when they already are as asked.
func (c *Client) editLabels(ctx context.Context, ref tracker.Ref, label string, want bool) error {
	v, err := c.read(ctx, ref)
	if err != nil {
		return err
	}
	is := func(l string) bool { return strings.EqualFold(l, label) }
	if slices.ContainsFunc(v.Labels, is) == want {
		return nil
	}
	labels := slices.DeleteFunc(append([]string{}, v.Labels...), is)
	if want {
		labels = append(labels, label)
	}
	return c.patch(ctx, ref, map[string]any{"labels": labels})
}
