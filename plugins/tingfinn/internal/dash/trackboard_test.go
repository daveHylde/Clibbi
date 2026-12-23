package dash

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/track"
)

const (
	trackToken    = "pat_secret-0123456789"
	trackSessions = `{"version":1,"repo":"o/r","kids":[{"name":"kid-a","issue":"ABC-5","title":"Theirs, worked here","state":"working","tab":"kid-a"}]}`
)

// trackIssue is one issue of the fake Track: assignee "" is nobody.
type trackIssue struct {
	n                int
	title            string
	status, priority string // "" = todo, none
	assignee         string
	parent           int
	label            string
	blockedBy        int
	age              int // days since the last update
}

// fakeTrack plays Track: it answers /auth/me as me@test, the issue
// list and each issue's links, and logs what was asked.
type fakeTrack struct {
	mu     sync.Mutex
	since  time.Time // when the issues of age 0 were updated
	issues []trackIssue
	fail   int // answer every request with this status; 0 = as usual
	asked  []string
}

func trackKey(n int) string { return "ABC-" + string(numRef(n)) }

func (f *fakeTrack) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.asked = append(f.asked, r.URL.Path+"?"+r.URL.RawQuery)
	if f.fail != 0 {
		w.WriteHeader(f.fail)
		return
	}
	reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
	isClosed := func(s string) bool { return s == "done" || s == "wont_do" }
	view := func(i trackIssue) map[string]any {
		status, priority := i.status, i.priority
		if status == "" {
			status = "todo"
		}
		if priority == "" {
			priority = "none"
		}
		v := map[string]any{"key": trackKey(i.n), "title": i.title, "status": status, "priority": priority,
			"assignee": nil, "parent": nil, "labels": []string{}, "updated": f.since.Add(-time.Duration(i.age) * 24 * time.Hour)}
		if i.assignee != "" {
			v["assignee"] = i.assignee
		}
		if i.parent != 0 {
			v["parent"] = trackKey(i.parent)
		}
		if i.label != "" {
			v["labels"] = []string{i.label}
		}
		return v
	}
	switch path := r.URL.Path; {
	case path == "/auth/me":
		reply(map[string]any{"email": "me@test"})
	case path == "/api/issues":
		items := []any{}
		for _, i := range f.issues {
			if isClosed(i.status) == (r.URL.Query().Get("open") == "false") {
				items = append(items, view(i))
			}
		}
		reply(map[string]any{"items": items, "nextCursor": nil})
	default:
		for _, i := range f.issues {
			if path == "/api/issues/"+trackKey(i.n) {
				v := view(i)
				links := []any{}
				if i.blockedBy != 0 {
					links = append(links, map[string]any{"type": "blocks", "direction": "in", "key": trackKey(i.blockedBy), "status": "todo"})
				}
				v["links"] = links
				reply(v)
				return
			}
		}
		w.WriteHeader(http.StatusNotFound)
	}
}

// times counts the requests whose path and query start with prefix.
func (f *fakeTrack) times(prefix string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	n := 0
	for _, a := range f.asked {
		if strings.HasPrefix(a, prefix) {
			n++
		}
	}
	return n
}

func (f *fakeTrack) set(change func(f *fakeTrack)) {
	f.mu.Lock()
	defer f.mu.Unlock()
	change(f)
}

var queueIssues = []trackIssue{
	{n: 1, title: "Mine", assignee: "me@test", priority: "high", status: "in_progress"},
	{n: 2, title: "Free", priority: "low", blockedBy: 1},
	{n: 3, title: "Theirs", assignee: "other@test", priority: "high"},
	{n: 5, title: "Theirs, worked here", assignee: "other@test", priority: "medium"},
	{n: 10, title: "Sub mine", assignee: "me@test", parent: 1, status: "done"},
	{n: 11, title: "Sub theirs", assignee: "other@test", parent: 1, status: "wont_do"},
	{n: 12, title: "Sub open", assignee: "other@test", parent: 1},
	{n: 13, title: "Free done", status: "done"},
	{n: 14, title: "Theirs done", assignee: "other@test", status: "done"},
	{n: 15, title: "Mine long done", assignee: "me@test", status: "done", age: 40},
	{n: 20, title: "Untriaged theirs", assignee: "other@test", label: "needs-triage"},
}

// trackBoard is the board of a repo whose issues are on a fake Track, the
// token saved and lasting 60 days.
func trackBoard(t *testing.T, issues []trackIssue, prs string) (*Model, *fakeTrack, *fakeRunner, track.Store, track.Board) {
	t.Helper()
	m, f, _ := overviewTest(t)
	m.ov.decisions, m.ov.sessions = boardFiles(t, t.TempDir(), "", trackSessions)
	f.can(prsPrefix, `{"data":{"repository":{"pullRequests":{"nodes":[`+prs+`]}}}}`)
	ft := &fakeTrack{issues: slices.Clone(issues), since: time.Now()}
	s := httptest.NewTLSServer(ft)
	t.Cleanup(s.Close)
	b := track.Board{Host: strings.TrimPrefix(s.URL, "https://"), Queue: "ABC"}
	store := track.Store{Dir: t.TempDir()}
	saveToken(t, store, b, 60)
	m.SetSource(&track.Source{Board: b, Store: store, Transport: s.Client().Transport})
	m.ovFiles(true)
	drive(t, m, m.ovLoad(true, true))
	return m, ft, f, store, b
}

func saveToken(t *testing.T, store track.Store, b track.Board, days int) {
	t.Helper()
	if err := store.Save(b.Host, track.Token{Value: trackToken, Expires: time.Now().Add(time.Duration(days) * 24 * time.Hour)}); err != nil {
		t.Fatal(err)
	}
}

func TestTrackBoardRows(t *testing.T) {
	m, _, _, _, _ := trackBoard(t, queueIssues, "")
	for name, s := range map[string]string{"screen": screenText(m), "snapshot": m.Snapshot()} {
		t.Run(name, func(t *testing.T) {
			inOrder(t, s, "HIGH · 1", "ABC-1 Mine", "MEDIUM · 1", "ABC-5 Theirs, worked here", "LOW · 1", "ABC-2 Free", "waits for ABC-1",
				"Done 2 · won't do 0 (last 30 days)", "Needs triage", "ABC-20 Untriaged theirs")
			if !strings.Contains(s, "2/3") {
				t.Errorf("progress does not count every sub-issue:\n%s", s)
			}
			for _, gone := range []string{"ABC-3 ", "ABC-12", "Theirs done", "#5"} {
				if strings.Contains(s, gone) {
					t.Errorf("shows %q:\n%s", gone, s)
				}
			}
		})
	}
}

func trackPR(n int, title, more string) string {
	return fmt.Sprintf(`{"number":%d,"title":%q,"author":{"login":"erin"},"mergeStateStatus":"CLEAN","commits":{"nodes":[]},"reviewThreads":{"nodes":[]}%s}`, n, title, more)
}

func TestTrackBoardTiesPRs(t *testing.T) {
	m, _, _, _, _ := trackBoard(t, []trackIssue{
		{n: 1, title: "By branch", assignee: "other@test"},
		{n: 2, title: "By title", assignee: "other@test"},
		{n: 3, title: "Only the key of another queue", assignee: "other@test"},
		{n: 5, title: "By session"},
		{n: 6, title: "Also named by it"},
	}, strings.Join([]string{
		trackPR(51, "Board", `,"headRefName":"agent/abc-1-board"`),
		trackPR(52, "fix the grid (ABC-2)", ""),
		trackPR(53, "XYZ-3 and XABC-3", `,"headRefName":"xyz-3"`),
		trackPR(43, "Follows ABC-6", ""),
	}, ","))
	m.ov.doc.Kids[0].PR = 43
	m.ovRebuild()
	s := screenText(m)
	for ref, want := range map[string]string{"ABC-1": "#51", "ABC-2": "#52", "ABC-5": "#43"} {
		if row := rowOf(t, s, ref); !strings.Contains(row, want) {
			t.Errorf("row %s = %q, want PR %s", ref, row, want)
		}
	}
	if row := rowOf(t, s, "ABC-6"); strings.Contains(row, "#43") {
		t.Errorf("a PR with a session ties by key too: %q", row)
	}
	if strings.Contains(s, "ABC-3 Only") {
		t.Errorf("another queue's key tied a PR:\n%s", s)
	}
	inOrder(t, s, "Off board", "#53")
}

func TestTrackBoardEnterOpensTheIssue(t *testing.T) {
	m, _, f, _, b := trackBoard(t, queueIssues, "")
	var opened []string
	m.open = func(url string) error { opened = append(opened, url); return nil }
	selectRow(t, m, "Free")
	key(t, m, "enter")
	if want := "https://" + b.Host + "/issues/ABC-2"; len(opened) != 1 || opened[0] != want || f.called("browse") != 0 {
		t.Errorf("enter opened %v (gh %d), want %s", opened, f.called("browse"), want)
	}
	if m.status != "opened ABC-2 in the browser" {
		t.Errorf("status = %q", m.status)
	}
}

// reload reads the board again, as the next slow round does.
func reload(t *testing.T, m *Model) (screen, snapshot string) {
	t.Helper()
	drive(t, m, m.ovLoad(false, true))
	return screenText(m), m.Snapshot()
}

func TestTrackBoardSaysWhenTheTokenExpires(t *testing.T) {
	m, _, _, store, b := trackBoard(t, queueIssues, "")
	if s := screenText(m); strings.Contains(s, "expires") {
		t.Errorf("expiry said 60 days ahead:\n%s", s)
	}
	saveToken(t, store, b, 10)
	screen, snap := reload(t, m)
	day := time.Now().Add(10 * 24 * time.Hour).Format(time.DateOnly)
	for _, s := range []string{screen, snap} {
		inOrder(t, s, "expires "+day, "tingfinn token", "ABC-1 Mine")
		if !strings.Contains(s, "in progress") {
			t.Errorf("the notice hides the statuses:\n%s", s)
		}
	}
	if i := slices.IndexFunc(m.rows, func(r ovRow) bool { return r.key == "board-notice" }); i < 0 || len(m.rows[i].lines) == 0 {
		t.Errorf("no notice row: %v", m.rows)
	}
}

func TestTrackBoardWithoutAGoodToken(t *testing.T) {
	m, ft, _, store, b := trackBoard(t, queueIssues, "")
	red := func(want ...string) {
		t.Helper()
		screen, snap := reload(t, m)
		for _, s := range []string{screen, snap} {
			inOrder(t, s, append(want, "ABC-1 Mine")...)
			if strings.Contains(s, trackToken) {
				t.Errorf("the token is shown:\n%s", s)
			}
		}
		if i := slices.IndexFunc(m.rows, func(r ovRow) bool { return r.key == "issues-err" }); i < 0 {
			t.Errorf("no red line: %s", screen)
		}
	}
	ft.set(func(f *fakeTrack) { f.fail = http.StatusUnauthorized })
	red("rejected the token", "tingfinn token")
	saveToken(t, store, b, -1)
	red("expired", "tingfinn token")
	if slices.ContainsFunc(m.rows, func(r ovRow) bool { return r.key == "board-notice" }) {
		t.Errorf("an expired token is also about to expire:\n%s", screenText(m))
	}
	if err := os.RemoveAll(store.Dir); err != nil {
		t.Fatal(err)
	}
	red("no Track token", "tingfinn token")
	ft.set(func(f *fakeTrack) { f.fail = 0 })
	saveToken(t, store, b, 60)
	if screen, _ := reload(t, m); strings.Contains(screen, "tingfinn token") {
		t.Errorf("a saved token does not take effect:\n%s", screen)
	}
}

func TestTrackBoardKeepsTheLastReadThroughAnOutage(t *testing.T) {
	m, ft, f, _, _ := trackBoard(t, queueIssues, "")
	ft.set(func(ft *fakeTrack) { ft.fail = http.StatusBadGateway })
	f.can(prsPrefix, `{"data":{"repository":{"pullRequests":{"nodes":[`+trackPR(60, "Still read", "")+`]}}}}`)
	screen, _ := reload(t, m)
	inOrder(t, screen, "Track at", "502", "ABC-1 Mine", "Done 2", "Still read")
	if strings.Count(screen, "502") != 1 {
		t.Errorf("error said more than once:\n%s", screen)
	}
}

// A round asks Track for the two lists, and an issue's links only when the
// issue changed: GitHub's rounds set the pace.
func TestTrackBoardAsksLittle(t *testing.T) {
	m, ft, _, _, _ := trackBoard(t, queueIssues, "")
	lists, links := ft.times("/api/issues?"), ft.times("/api/issues/")
	if lists != 2 || links == 0 {
		t.Fatalf("first round: %d lists, %d links", lists, links)
	}
	drive(t, m, m.ovLoad(false, true))
	if l, n := ft.times("/api/issues?")-lists, ft.times("/api/issues/")-links; l != 2 || n != 0 {
		t.Errorf("second round: %d lists, %d links", l, n)
	}
	if n := ft.times("/auth/me"); n != 1 {
		t.Errorf("asked who the user is %d times", n)
	}
	ft.set(func(f *fakeTrack) { f.issues[0].status = "done" })
	screen, _ := reload(t, m)
	if strings.Contains(screen, "waits for ABC-1") {
		t.Errorf("a closed blocker still blocks:\n%s", screen)
	}
}
