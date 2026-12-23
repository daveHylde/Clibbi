package dash

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"
)

const (
	listPrefix     = "api graphql -f query=query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){issues("
	projectsPrefix = "api graphql -f query=query($owner:String!,$name:String!){repository(owner:$owner,name:$name){projectsV2("
	itemsPrefix    = "api graphql -f query=query($owner:String!,$name:String!,$number:Int!,$status:String!,$priority:String!,$after:String)"
	closedPrefix   = "api graphql -f query=query($owner:String!,$name:String!,$since:DateTime!,$after:String)"
	prsPrefix      = "api graphql -f query=query($owner:String!,$name:String!){repository(owner:$owner,name:$name){pullRequests("
)

// boardIssue is one open issue of the fake GitHub: its project status and
// priority ("" = not set), and the day of December 2026 it was last updated.
type boardIssue struct {
	n                int
	title            string
	status, priority string
	day              int
	label            string
	parent           int
	subs             string // its sub-issues' states, "cco": two closed, one open
	blockers         []int
}

// fakeBoard cans GitHub's answers for a repo with a project holding issues.
func fakeBoard(f *fakeRunner, issues ...boardIssue) {
	var nodes, items []string
	for _, i := range issues {
		title, _ := json.Marshal(i.title)
		labels := ""
		if i.label != "" {
			labels = fmt.Sprintf(`{"name":%q}`, i.label)
		}
		var subs, blockers []string
		for _, c := range i.subs {
			subs = append(subs, map[rune]string{'c': `{"state":"CLOSED"}`, 'o': `{"state":"OPEN"}`}[c])
		}
		for _, b := range i.blockers {
			blockers = append(blockers, fmt.Sprintf(`{"number":%d,"state":"OPEN","repository":{"nameWithOwner":"o/r"}}`, b))
		}
		parent := "null"
		if i.parent != 0 {
			parent = fmt.Sprintf(`{"number":%d,"repository":{"nameWithOwner":"o/r"}}`, i.parent)
		}
		nodes = append(nodes, fmt.Sprintf(`{"number":%d,"title":%s,"state":"OPEN","updatedAt":"2026-12-%02dT10:00:00Z","labels":{"nodes":[%s]},"parent":%s,"subIssues":{"nodes":[%s]},"blockedBy":{"nodes":[%s]}}`,
			i.n, title, max(i.day, 1), labels, parent, strings.Join(subs, ","), strings.Join(blockers, ",")))
		value := func(v string) string {
			if v == "" {
				return "null"
			}
			return fmt.Sprintf(`{"name":%q}`, v)
		}
		items = append(items, fmt.Sprintf(`{"content":{"number":%d,"repository":{"nameWithOwner":"o/r"}},"status":%s,"priority":%s}`,
			i.n, value(i.status), value(i.priority)))
	}
	f.can(projectsPrefix, `{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P","number":1}]}}}}`)
	f.can(listPrefix, `{"data":{"repository":{"issues":{"nodes":[`+strings.Join(nodes, ",")+`]}}}}`)
	f.can(itemsPrefix, `{"data":{"repository":{"projectV2":{"items":{"nodes":[`+strings.Join(items, ",")+`]}}}}}`)
}

// closedJSON is done issues closed yesterday, won't-do ones too, and one done
// forty days ago that was touched since.
func closedJSON(done, wontDo int) string {
	var nodes []string
	add := func(n int, reason string, ago time.Duration) {
		for range n {
			nodes = append(nodes, fmt.Sprintf(`{"number":%d,"state":"CLOSED","stateReason":%q,"closedAt":%q}`,
				100+len(nodes), reason, time.Now().Add(-ago).UTC().Format(time.RFC3339)))
		}
	}
	add(done, "COMPLETED", 24*time.Hour)
	add(wontDo, "NOT_PLANNED", 24*time.Hour)
	add(1, "COMPLETED", 40*24*time.Hour)
	return `{"data":{"repository":{"issues":{"nodes":[` + strings.Join(nodes, ",") + `]}}}}`
}

var fiveIssues = []boardIssue{
	{n: 74, title: "Theme", status: "Review", priority: "Critical"},
	{n: 75, title: "Grid", status: "Todo", priority: "High", day: 20},
	{n: 72, title: "Popover", status: "In progress", priority: "High", day: 2},
	{n: 76, title: "Table", status: "Todo", priority: "High", day: 21},
	{n: 77, title: "Loose end"},
	{n: 9, title: "Untriaged thing", label: "needs-triage", priority: "Critical"},
}

// inOrder fails unless s holds each of want after the one before.
func inOrder(t *testing.T, s string, want ...string) {
	t.Helper()
	at := 0
	for _, w := range want {
		i := strings.Index(s[at:], w)
		if i < 0 {
			t.Fatalf("missing %q (in order) in:\n%s", w, s)
		}
		at += i + len(w)
	}
}

func TestBoardGroupsByPriorityAndSortsByStatusThenUpdated(t *testing.T) {
	m, f, _ := overviewTest(t)
	fakeBoard(f, fiveIssues...)
	f.can(closedPrefix, closedJSON(4, 1))
	drive(t, m, m.ovLoad(false, true))
	for name, s := range map[string]string{"screen": screenText(m), "snapshot": m.Snapshot()} {
		t.Run(name, func(t *testing.T) {
			inOrder(t, s, "CRITICAL · 1", "#74 Theme", "review",
				"HIGH · 3", "#72 Popover", "in progress", "#76 Table", "todo", "#75 Grid",
				"NO PRIORITY · 1", "#77 Loose end",
				"Done 4 · won't do 1 (last 30 days)",
				"Needs triage", "#9 Untriaged thing")
			if strings.Count(s, "#9 Untriaged thing") != 1 || strings.Contains(s, "MEDIUM") || strings.Contains(s, "LOW ·") {
				t.Errorf("triage issue listed twice or empty group shown:\n%s", s)
			}
		})
	}
}

// kid-a is on #5 by the sessions file, stray-fix on #6 by the adopted list;
// PRs tie by session, closing reference and spec branch.
func joinedBoard(t *testing.T) (*Model, *fakeRunner, *fakeHerdr) {
	t.Helper()
	m, f, h := overviewTest(t)
	fakeBoard(f,
		boardIssue{n: 5, title: "Overview tab", status: "In progress", priority: "High"},
		boardIssue{n: 6, title: "Hotfix", status: "Todo", priority: "Low"},
		boardIssue{n: 7, title: "Closed by a PR", status: "Review", priority: "Low"},
		boardIssue{n: 8, title: "Spec", status: "Review", priority: "Medium"})
	pr := func(n int, title, more string) string {
		return fmt.Sprintf(`{"number":%d,"title":%q,"author":{"login":"erin"},"mergeStateStatus":"CLEAN","commits":{"nodes":[]},"reviewThreads":{"nodes":[]}%s}`, n, title, more)
	}
	f.can(prsPrefix, `{"data":{"repository":{"pullRequests":{"nodes":[`+strings.Join([]string{
		pr(43, "By session", ""),
		pr(50, "By closing", `,"closingIssuesReferences":{"nodes":[{"number":7,"repository":{"nameWithOwner":"o/r"}}]}`),
		pr(51, "By branch", `,"headRefName":"spec/8-board"`),
		pr(52, "Another repo's issue", `,"closingIssuesReferences":{"nodes":[{"number":6,"repository":{"nameWithOwner":"o/other"}}]}`),
		pr(53, "Second on spec", `,"headRefName":"spec/8-more"`),
	}, ",")+`]}}}}`)
	drive(t, m, m.ovLoad(false, true))
	return m, f, h
}

// rowOf is the board row of the issue ref, as shown.
func rowOf(t *testing.T, s, ref string) string {
	t.Helper()
	for _, l := range strings.Split(s, "\n") {
		if strings.HasPrefix(strings.TrimLeft(l, "│ "), ref+" ") {
			return strings.Join(strings.Fields(l), " ")
		}
	}
	t.Fatalf("no row %s in:\n%s", ref, s)
	return ""
}

func TestBoardRowsCarrySessionAndPR(t *testing.T) {
	m, _, _ := joinedBoard(t)
	s := screenText(m)
	for ref, want := range map[string]string{
		"#5": "#5 Overview tab in progress ● working [2] #43 ! dangling",
		"#6": "#6 Hotfix todo",
		"#7": "#7 Closed by a PR review #50 ! dangling",
		"#8": "#8 Spec review #51 ! dangling +1",
	} {
		got := strings.TrimRight(rowOf(t, s, ref), " │")
		if ref == "#5" {
			want = strings.Replace(want, "#43 ! dangling", "#43 ✔", 1) // kid-a's own
		}
		if ref == "#6" {
			want = "#6 Hotfix todo ? no tab" // stray-fix, adopted
			m.ov.doc.Kids[2].Issue = "6"
			m.ovRebuild()
			got = strings.TrimRight(rowOf(t, screenText(m), ref), " │")
		}
		if got != want {
			t.Errorf("row %s = %q, want %q", ref, got, want)
		}
	}
	// What has a row is not off the board; the rest is, the dangling PR marked.
	off := screenText(m)[strings.Index(screenText(m), "Off board"):]
	// An upcoming item without an issue is off board too.
	if !strings.Contains(off, "wizard: stripe keys · waits for kid-a PR #43 merged") {
		t.Errorf("Off board lacks the upcoming item:\n%s", off)
	}
	off = strings.ReplaceAll(off, "wizard: stripe keys · waits for kid-a PR #43 merged", "")
	for _, want := range []string{"! #52 Another repo's issue (erin) · dangling: no owner, ready", "herr-nilsson-r", "grill-search (no tab)"} {
		if !strings.Contains(off, want) {
			t.Errorf("Off board lacks %q:\n%s", want, off)
		}
	}
	for _, gone := range []string{"kid-a", "stray-fix", "#43", "#50", "#51", "#53"} {
		if strings.Contains(off, gone) {
			t.Errorf("Off board holds %q:\n%s", gone, off)
		}
	}
	// The snapshot keeps every open PR with its owner, and the plan in full.
	snap := m.Snapshot()
	for _, want := range []string{"PR #43 By session (erin) · ready, owner kid-a", "PR #50 By closing (erin) · dangling: no owner",
		"PR #51 By branch", "PR #53 Second on spec", "! #52 Another repo's issue", "1. actions (parallel with docs)", "wizard: stripe keys"} {
		if !strings.Contains(snap, want) {
			t.Errorf("snapshot lacks %q:\n%s", want, snap)
		}
	}
}

func TestBoardWithoutAProject(t *testing.T) {
	m, f, _ := overviewTest(t)
	f.can(projectsPrefix, `{"data":{"repository":{"projectsV2":{"nodes":[]}}}}`)
	drive(t, m, m.ovLoad(false, true))
	for name, s := range map[string]string{"screen": screenText(m), "snapshot": m.Snapshot()} {
		if strings.Count(s, "setup-project.sh") != 1 {
			t.Errorf("%s: want one line naming the setup script:\n%s", name, s)
		}
		inOrder(t, s, "setup-project.sh", "NO PRIORITY · 1", "#5 Overview tab")
		if strings.Contains(s, "HIGH") {
			t.Errorf("%s: priority group without a project:\n%s", name, s)
		}
	}
	if w := m.ov.warning; !strings.HasPrefix(w, "no status or priority") {
		t.Errorf("warning = %q", w)
	}
}

func TestBoardKeepsTheLastReadWhenGitHubIsDown(t *testing.T) {
	m, f, _ := overviewTest(t)
	f.down(errors.New("error connecting to api.github.com"))
	drive(t, m, m.ovLoad(false, true))
	for name, s := range map[string]string{"screen": screenText(m)} {
		inOrder(t, s, "error connecting to api.github.com", "HIGH · 1", "#5 Overview tab", "Done 0", "#9 Untriaged thing")
		if strings.Count(s, "error connecting") != 1 {
			t.Errorf("%s: error said more than once:\n%s", name, s)
		}
	}
	snap := New(m.c, "o/r", "", "")
	snap.herdr = m.herdr
	if s := snap.Snapshot(); !strings.Contains(s, "error connecting to api.github.com") {
		t.Errorf("snapshot hides the error:\n%s", s)
	}
}

// Every key works on a board row, and Enter goes to its session's tab, else
// opens the issue.
func TestBoardRowKeys(t *testing.T) {
	m, f, h := joinedBoard(t)
	selectRow(t, m, "Overview tab")
	key(t, m, "enter")
	if !h.has("tab focus w:t2") || f.called("browse") != 0 {
		t.Errorf("enter on a row with a session: herdr %v, gh %v", h.calls, f.calls)
	}
	selectRow(t, m, "Closed by a PR")
	key(t, m, "enter")
	if f.called("browse 7 ") != 1 {
		t.Errorf("enter on a row without a session: %v", f.calls)
	}
	m.ReadyGate, _ = fakeGate(t, "queued #50", 0)
	key(t, m, "e")
	key(t, m, "y")
	if m.status != "queued #50" {
		t.Errorf("e: status %q", m.status)
	}
	key(t, m, "M")
	if s := screenText(m); !strings.Contains(s, "about issue #7") {
		t.Errorf("M does not name the issue:\n%s", s)
	}
	key(t, m, "esc")
	key(t, m, "t")
	if _, ok := m.modal.(*pickerModal); !ok {
		t.Error("t did not open the merge mode picker")
	}
	key(t, m, "esc")
	m.ov.prs[1].AutoMerge = true
	m.ovRebuild()
	selectRow(t, m, "Closed by a PR")
	key(t, m, "x")
	key(t, m, "y")
	if f.called("pr merge 50 --disable-auto") != 1 {
		t.Errorf("x: %v", f.writes())
	}
	// a answers a waiting item; a board row has none.
	selectRow(t, m, "Closed by a PR")
	key(t, m, "a")
	if m.modal != nil {
		t.Error("a opened on a board row")
	}
}

// An open issue the project calls done or won't do is finished: #145 has those
// "appear only as counts for the last 30 days".
func TestBoardCountsAFinishedOpenIssueAndGivesItNoRow(t *testing.T) {
	m, f, _ := overviewTest(t)
	m.now = func() time.Time { return time.Date(2026, 12, 31, 12, 0, 0, 0, time.UTC) }
	fakeBoard(f,
		boardIssue{n: 5, title: "Overview tab", status: "Done", day: 20},
		boardIssue{n: 6, title: "Hotfix", status: "Won't do", day: 20, label: "needs-triage"},
		boardIssue{n: 7, title: "Long finished", status: "Done", day: 1},
		boardIssue{n: 8, title: "Still going", status: "Todo", day: 20})
	drive(t, m, m.ovLoad(false, true))
	s := screenText(m)
	inOrder(t, s, "#8 Still going", "Done 1 · won't do 1 (last 30 days)")
	for _, row := range strings.Split(s, "\n") {
		for _, gone := range []string{"#5 ", "#6 ", "#7 ", "Needs triage"} {
			if strings.HasPrefix(strings.TrimLeft(row, "│▶ "), gone) {
				t.Errorf("finished issue listed: %q", row)
			}
		}
	}
}
