package track

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

const secret = "pat_secret-0123456789"

var now = time.Date(2026, 5, 10, 12, 0, 0, 0, time.UTC)

// serve is a local Track running handle, and the board on it.
func serve(t *testing.T, handle http.HandlerFunc) (*httptest.Server, Board) {
	t.Helper()
	s := httptest.NewTLSServer(handle)
	t.Cleanup(s.Close)
	return s, Board{Host: strings.TrimPrefix(s.URL, "https://"), Queue: "ABC"}
}

func client(t *testing.T, handle http.HandlerFunc) *Client {
	s, b := serve(t, handle)
	return New(b, secret, s.Client().Transport)
}

func reply(w http.ResponseWriter, v any) { _ = json.NewEncoder(w).Encode(v) }

func item(n int, status string, updated time.Time) map[string]any {
	return map[string]any{"key": "ABC-" + strconv.Itoa(n), "status": status, "priority": "none", "updated": updated}
}

// noToken fails the test when text holds the token.
func noToken(t *testing.T, text string) {
	t.Helper()
	if strings.Contains(text, secret) {
		t.Errorf("the token is in %q", text)
	}
}

// pagedQueue answers 250 open issues and 150 closed ones, a day apart, 100 a page.
func pagedQueue(cursors *[]string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/issues" {
			reply(w, map[string]any{"key": strings.TrimPrefix(r.URL.Path, "/api/issues/")})
			return
		}
		q := r.URL.Query()
		from, _ := strconv.Atoi(q.Get("cursor"))
		limit, _ := strconv.Atoi(q.Get("limit"))
		if limit > 100 || limit == 0 {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		total, status := 250, "todo"
		if q.Get("open") == "false" {
			total, status = 150, "done"
			*cursors = append(*cursors, q.Get("cursor"))
		}
		var items []any
		for n := from; n < min(from+limit, total); n++ {
			items = append(items, item(n+1, status, now.AddDate(0, 0, -n)))
		}
		var next any
		if from+limit < total {
			next = strconv.Itoa(from + limit)
		}
		reply(w, map[string]any{"items": items, "nextCursor": next})
	}
}

func TestListPagesPast100(t *testing.T) {
	var cursors []string
	issues, _, err := client(t, pagedQueue(&cursors)).List(context.Background(), "")
	if err != nil || len(issues) != 250 || issues[249].Ref != "ABC-250" {
		t.Fatalf("got %d issues, %v", len(issues), err)
	}
}

func TestRecentIsAllOpenAndClosedBackTo90Days(t *testing.T) {
	var cursors []string
	issues, err := client(t, pagedQueue(&cursors)).Recent(context.Background(), now)
	if err != nil {
		t.Fatal(err)
	}
	open := 0
	for _, i := range issues {
		if i.Open {
			open++
		}
	}
	// Closed: updated 0 to 90 days ago; the first page holds them all.
	if open != 250 || len(issues)-open != 91 || len(cursors) != 1 {
		t.Errorf("%d open, %d closed, closed pages %q", open, len(issues)-open, cursors)
	}
}

func TestBlockers(t *testing.T) {
	link := func(kind, direction, key, status string) map[string]any {
		return map[string]any{"type": kind, "direction": direction, "key": key, "status": status}
	}
	show := func(links ...map[string]any) (tracker.Issue, error) {
		c := client(t, func(w http.ResponseWriter, _ *http.Request) {
			reply(w, map[string]any{"key": "ABC-1", "status": "todo", "links": links})
		})
		i, _, err := c.Show(context.Background(), "ABC-1")
		return i, err
	}
	i, err := show(link("blocks", "in", "ABC-2", "In progress"), link("blocks", "in", "ABC-3", "done"),
		link("blocks", "in", "ABC-4", "wont_do"), link("blocks", "out", "ABC-5", "todo"),
		link("duplicates", "in", "ABC-6", "todo"), link("blocks", "in", "XY-7", "new"))
	if err != nil || !slices.Equal(i.Blockers, []tracker.Ref{"ABC-2", "XY-7"}) {
		t.Errorf("blockers %v, %v", i.Blockers, err)
	}
	// Track says in or out, nothing else.
	for _, direction := range []string{"sideways", "inward", "In"} {
		if _, err := show(link("blocks", direction, "ABC-2", "todo")); err == nil || !strings.Contains(err.Error(), direction) {
			t.Errorf("unknown direction %q: %v", direction, err)
		}
	}
}

func TestFailuresSayWhatToDo(t *testing.T) {
	for name, c := range map[string]struct {
		handle http.HandlerFunc
		want   string
	}{
		"rejected":  {func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(401) }, "run `tingfinn token`"},
		"forbidden": {func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(403) }, "run `tingfinn token`"},
		"echoing": {func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(500)
			_, _ = w.Write([]byte("failed for " + r.Header.Get("Authorization")))
		}, "failed for Bearer [token]"},
		"not JSON": {func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("<html>")) }, "cannot read"},
	} {
		t.Run(name, func(t *testing.T) {
			_, _, err := client(t, c.handle).Show(context.Background(), "ABC-1")
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("got %v, want %q", err, c.want)
			}
			noToken(t, err.Error())
		})
	}
}

func TestUnreachableServer(t *testing.T) {
	s, b := serve(t, nil)
	s.Close()
	c := New(b, secret, s.Client().Transport)
	_, _, listErr := c.List(context.Background(), "")
	for _, err := range []error{listErr, c.SetStatus(context.Background(), "ABC-1", tracker.Review)} {
		if err == nil || !strings.Contains(err.Error(), "cannot reach Track at "+b.Host) {
			t.Fatalf("got %v", err)
		}
		noToken(t, err.Error())
	}
}

func TestRedirectIsNotFollowed(t *testing.T) {
	other := 0
	there, _ := serve(t, func(http.ResponseWriter, *http.Request) { other++ })
	c := client(t, func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, there.URL+r.URL.Path, http.StatusTemporaryRedirect)
	})
	_, _, err := c.Show(context.Background(), "ABC-1")
	if err == nil || !strings.Contains(err.Error(), "redirect") || other != 0 {
		t.Errorf("err %v, %d calls to the other host", err, other)
	}
}

func TestANumberIsNotATrackKey(t *testing.T) {
	calls := 0
	c := client(t, func(http.ResponseWriter, *http.Request) { calls++ })
	if _, _, err := c.Show(context.Background(), "5"); err == nil || calls != 0 {
		t.Errorf("err %v after %d calls", err, calls)
	}
}

// repo writes files, path to text, into a new directory.
func repo(t *testing.T, files map[string]string) string {
	t.Helper()
	root := t.TempDir()
	for path, text := range files {
		full := filepath.Join(root, path)
		if err := errors.Join(os.MkdirAll(filepath.Dir(full), 0o755), os.WriteFile(full, []byte(text), 0o644)); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func TestFind(t *testing.T) {
	const link = "See <https://Track.example.test/board/ABC>."
	want := Board{Host: "track.example.test", Queue: "ABC"}
	for name, c := range map[string]struct {
		files map[string]string
		track bool
	}{
		"no doc":  {nil, false},
		"no link": {map[string]string{trackerDoc: "GitHub Issues at https://github.com/o/r/issues"}, false},
		"default": {map[string]string{trackerDoc: link}, true},
		"named in AGENTS.md": {map[string]string{"AGENTS.md": "### Issue tracker\n\nSee `docs/work.md`.\n",
			"docs/work.md": link}, true},
		"named in CLAUDE.md": {map[string]string{"CLAUDE.md": "Issues: notes/issue-tracker.md\n",
			"notes/issue-tracker.md": link}, true},
		"named doc is GitHub": {map[string]string{"AGENTS.md": "## Issue tracker\nSee docs/work.md\n",
			"docs/work.md": "GitHub", trackerDoc: link}, false},
		"other docs do not name it": {map[string]string{"AGENTS.md": "## Domain\nSee docs/domain.md\n",
			"docs/domain.md": link}, false},
	} {
		t.Run(name, func(t *testing.T) {
			b, onTrack, err := Find(repo(t, c.files))
			if err != nil || onTrack != c.track || onTrack && b != want {
				t.Errorf("got %v %v %v", b, onTrack, err)
			}
		})
	}
}

// The setup skill's Track tracker doc is one Find reads.
func TestFindReadsTheSeedTrackerDoc(t *testing.T) {
	seed, err := os.ReadFile("../../../pb/skills/setup-matt-pocock-skills/issue-tracker-track.md")
	if err != nil {
		t.Fatal(err)
	}
	b, onTrack, err := Find(repo(t, map[string]string{trackerDoc: string(seed)}))
	if want := (Board{Host: "track.example.com", Queue: "ABC"}); err != nil || !onTrack || b != want {
		t.Errorf("got %v %v %v", b, onTrack, err)
	}
}

func TestOpenTakesOnlyItsHostsToken(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	if err := store.Save("one.example.test", Token{Value: secret}); err != nil {
		t.Fatal(err)
	}
	root := repo(t, map[string]string{trackerDoc: "https://two.example.test/board/ABC"})
	_, onTrack, err := Open(root, store, nil)
	if !onTrack || err == nil || !strings.Contains(err.Error(), "no Track token for two.example.test; run `tingfinn token`") {
		t.Errorf("got %v %v", onTrack, err)
	}
	if tr, onTrack, err := Open(repo(t, nil), store, nil); tr != nil || onTrack || err != nil {
		t.Errorf("a GitHub repo: %v %v %v", tr, onTrack, err)
	}
}

func TestABrokenTokenFileIsNotQuoted(t *testing.T) {
	store := Store{Dir: t.TempDir()}
	if err := store.Save("h", Token{Value: secret}); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(store.path("h"), []byte(secret), 0o600); err != nil {
		t.Fatal(err)
	}
	_, err := store.Load("h")
	if err == nil || !strings.Contains(err.Error(), "tingfinn token") {
		t.Fatal(err)
	}
	noToken(t, err.Error())
}

// login runs `tingfinn token` against a Track answering handle, the user
// typing answers in turn; it returns what was shown and what was stored.
func login(t *testing.T, handle http.HandlerFunc, answers ...string) (string, Token, fs.FileMode, error) {
	t.Helper()
	s, b := serve(t, handle)
	var shown strings.Builder
	store := Store{Dir: t.TempDir()}
	err := Login{Board: b, Store: store, Transport: s.Client().Transport, Out: &shown, Now: now,
		Ask: func(prompt string, hidden bool) (string, error) {
			shown.WriteString(prompt)
			if hidden != strings.HasPrefix(prompt, "Personal token") {
				t.Errorf("prompt %q hidden %v", prompt, hidden)
			}
			a := answers[0]
			answers = answers[1:]
			return a, nil
		}}.Run(context.Background())
	if err != nil {
		shown.WriteString(err.Error())
	}
	noToken(t, shown.String())
	token, _ := store.Load(b.Host)
	var mode fs.FileMode
	if info, err := os.Stat(store.path(b.Host)); err == nil {
		mode = info.Mode().Perm()
	}
	return shown.String(), token, mode, err
}

// account answers who the token is and, unless tokens is nil, its token list.
func account(tokens []any) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Header.Get("Authorization") != "Bearer "+secret:
			w.WriteHeader(401)
		case r.URL.Path == "/auth/me":
			reply(w, map[string]any{"email": nil, "name": "Kim"})
		case tokens == nil:
			w.WriteHeader(401)
		default:
			reply(w, tokens)
		}
	}
}

func TestLoginStoresTheTokenWithItsExpiry(t *testing.T) {
	list := []any{map[string]any{"prefix": "pat_other", "expiresAt": "2026-07-01T00:00:00Z"},
		map[string]any{"prefix": "pat_secr", "expiresAt": "2026-06-01T00:00:00Z"},
		map[string]any{"prefix": nil, "expiresAt": "2026-07-02T00:00:00Z"}}
	shown, token, mode, err := login(t, account(list), " "+secret+"\n")
	if err != nil || token.Value != secret || mode != 0o600 || token.Expires.Format(time.DateOnly) != "2026-06-01" {
		t.Errorf("%v %q mode %v", err, shown, mode)
	}
}

func TestLoginAsksForTheExpiryWhenTrackDoesNotGiveIt(t *testing.T) {
	for name, tokens := range map[string][]any{"refused": nil, "not listed": {}} {
		t.Run(name, func(t *testing.T) {
			_, token, mode, err := login(t, account(tokens), secret, "2026-08-01")
			if err != nil || mode != 0o600 || token.Expires.Format(time.DateOnly) != "2026-08-01" {
				t.Errorf("%v, mode %v, %v", err, mode, token.Expires)
			}
		})
	}
}

func TestLoginSavesNothingItCannotTrust(t *testing.T) {
	for name, answers := range map[string][]string{
		"nothing typed": {""},
		"spaces inside": {"two words"},
		"rejected":      {"pat_wrong"},
		"no date":       {secret, secret},
		"past date":     {secret, "2026-05-09"},
		"too far ahead": {secret, "2026-09-01"},
	} {
		t.Run(name, func(t *testing.T) {
			_, _, mode, err := login(t, account(nil), answers...)
			if err == nil || mode != 0 {
				t.Errorf("err %v, mode %v", err, mode)
			}
		})
	}
}
