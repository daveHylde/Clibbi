package track

import (
	"context"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

const (
	// expiryNotice is how long before a token expires the board says so.
	expiryNotice = 14 * 24 * time.Hour
	// linksFor is how long an unchanged issue's blockers are kept: adding or
	// removing a link does not change an issue's last update.
	linksFor = 10 * time.Minute
)

// Source is a queue as the board reads it, round after round. The token is read
// each round, so a new one takes effect without a restart. Its methods are not
// safe to call at the same time.
type Source struct {
	Board     Board
	Store     Store
	Transport http.RoundTripper // nil for the default

	client  *Client
	email   string // whose the token is
	expires time.Time
	links   map[tracker.Ref]linked
	closed  []tracker.Issue // the closed issues the last List read
	err     error           // why it failed
}

// linked is an issue's blockers as last read.
type linked struct {
	blockers      []tracker.Ref
	updated, read time.Time
}

// Queue is the key prefix of the queue's issues.
func (s *Source) Queue() string { return s.Board.Queue }

// Notice says when the token expires, from 14 days before until it does; else
// "". An expired one Track rejects is List's error to report.
func (s *Source) Notice() string {
	if left := time.Until(s.expires); left <= 0 || left > expiryNotice {
		return ""
	}
	return fmt.Sprintf("the Track token for %s expires %s; run %s to save a new one", s.Board.Host, s.expires.Format(time.DateOnly), command)
}

// connect is the client for the token as it is saved now.
func (s *Source) connect(ctx context.Context) (*Client, error) {
	token, err := s.Store.Load(s.Board.Host)
	if err != nil {
		s.expires = time.Time{}
		return nil, err
	}
	s.expires = token.Expires
	if s.client == nil || s.client.token != token.Value {
		s.client, s.email = New(s.Board, token.Value, s.Transport), ""
	}
	if s.email == "" {
		var me struct{ Email string }
		if err := s.client.call(ctx, http.MethodGet, "/auth/me", nil, nil, &me); err != nil {
			return nil, err
		}
		s.email = me.Email
	}
	return s.client, nil
}

// List is the queue's open issues, whoever has them, each with its blockers and
// the progress of its sub-issues; Others marks someone else's.
func (s *Source) List(ctx context.Context, label string) ([]tracker.Issue, string, error) {
	out, closed, err := s.read(ctx, label)
	s.closed, s.err = closed, err
	if err != nil && !s.expires.IsZero() && time.Now().After(s.expires) {
		err = fmt.Errorf("the Track token for %s expired %s; run %s to save a new one", s.Board.Host, s.expires.Format(time.DateOnly), command)
		s.err = err
	}
	return out, "", err
}

func (s *Source) read(ctx context.Context, label string) (open, closedIssues []tracker.Issue, err error) {
	c, err := s.connect(ctx)
	if err != nil {
		return nil, nil, err
	}
	all, err := c.Recent(ctx, time.Now())
	if err != nil {
		return nil, nil, err
	}
	progress := map[tracker.Ref]tracker.Progress{}
	over := map[tracker.Ref]bool{}
	for _, i := range all {
		over[i.Ref] = !i.Open
		if i.Parent == "" {
			continue
		}
		p := progress[i.Parent]
		p.Total++
		if !i.Open {
			p.Done++
		}
		progress[i.Parent] = p
	}
	open = []tracker.Issue{}
	for _, i := range all {
		i.Others = i.Assignee != "" && s.email != "" && !strings.EqualFold(i.Assignee, s.email)
		i.Progress = progress[i.Ref]
		switch {
		case !i.Open:
			closedIssues = append(closedIssues, i)
		case label == "" || slices.ContainsFunc(i.Labels, func(l string) bool { return strings.EqualFold(l, label) }):
			open = append(open, i)
		}
	}
	if err := s.block(ctx, c, open, over); err != nil {
		return nil, nil, err
	}
	return open, closedIssues, nil
}

// block fills the blockers of open, asking only for the issues that changed or
// were read linksFor ago; a blocker known to be over is dropped.
func (s *Source) block(ctx context.Context, c *Client, open []tracker.Issue, over map[tracker.Ref]bool) error {
	now := time.Now()
	var stale []tracker.Ref
	for _, i := range open {
		if l, ok := s.links[i.Ref]; !ok || !l.updated.Equal(i.Updated) || now.Sub(l.read) >= linksFor {
			stale = append(stale, i.Ref)
		}
	}
	got, err := c.blockersOf(ctx, stale)
	if err != nil {
		return err
	}
	next := map[tracker.Ref]linked{}
	for n := range open {
		i := &open[n]
		l := s.links[i.Ref]
		if at := slices.Index(stale, i.Ref); at >= 0 {
			l = linked{blockers: got[at], updated: i.Updated, read: now}
		}
		next[i.Ref] = l
		i.Blockers = slices.DeleteFunc(slices.Clone(l.blockers), func(r tracker.Ref) bool { return over[r] })
	}
	s.links = next
	return nil
}

// Closed is the issues the user or nobody has that the last List found closed
// and updated since then; Track says no other time of closing.
func (s *Source) Closed(_ context.Context, since time.Time) ([]tracker.Issue, error) {
	if s.err != nil {
		return nil, s.err
	}
	out := []tracker.Issue{}
	for _, i := range s.closed {
		if !i.Others && !i.Updated.Before(since) {
			out = append(out, i)
		}
	}
	return out, nil
}
