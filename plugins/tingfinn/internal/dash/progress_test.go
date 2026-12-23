package dash

import (
	"strconv"
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"
)

// A spec #20 with sub-issues: #21 with a session, #22 idle, #23 on the spec's
// own PR only, #24 with a PR of its own, #25 with a waiting item. #31 has a
// session and a parent that has no row.
func specBoard(t *testing.T) *Model {
	t.Helper()
	m, f, _ := overviewTest(t)
	dp, sp := boardFiles(t, t.TempDir(), `{"version":1,"repo":"o/r",
"waiting":[{"tab":"x","what":"look at it","issue":25}],
"upcoming":[{"what":"wizard: keys","waits_for":"the key from ops","issue":"40"},
 {"what":"wizard: dns (#41)","waits_for":""},
 {"what":"nobody's wizard","waits_for":"a sign-off"}],
"plan":[{"item":"Old name (#99)"},{"item":"Follows #5: later thing (#41)"},{"item":"first word","issue":40},{"item":"tidy the docs"}]}`,
		`{"version":1,"repo":"o/r","kids":[{"name":"spec20-owner","role":"implementation","issue":20,"pr":60,"tab":"spec20"},
{"name":"t21","issue":"21","tab":"t21"},{"name":"t31","issue":31,"tab":"t31"}]}`)
	m.ov.decisions, m.ov.sessions = dp, sp
	m.ovFiles(true)
	fakeBoard(f,
		boardIssue{n: 20, title: "A spec with a rather long title that must be cut", status: "In progress", priority: "High", subs: "ccooooo"},
		boardIssue{n: 21, title: "Active ticket", status: "In progress", priority: "Low", parent: 20},
		boardIssue{n: 22, title: "Idle ticket", status: "Todo", parent: 20},
		boardIssue{n: 23, title: "Shared PR ticket", status: "Todo", parent: 20},
		boardIssue{n: 24, title: "Own PR ticket", status: "Todo", parent: 20},
		boardIssue{n: 25, title: "Waiting ticket", status: "Backlog", parent: 20},
		boardIssue{n: 31, title: "Orphaned ticket", status: "Todo", priority: "Low", parent: 30},
		boardIssue{n: 40, title: "Second on plan", status: "Todo", priority: "Medium", day: 2},
		boardIssue{n: 41, title: "First on plan", status: "Todo", priority: "Medium", day: 1, blockers: []int{70}},
		boardIssue{n: 42, title: "Not planned", status: "Todo", priority: "Medium", day: 20, blockers: []int{70, 71}})
	pr := func(n int, more string) string {
		return `{"number":` + strconv.Itoa(n) + `,"title":"t","author":{"login":"erin"},"mergeStateStatus":"CLEAN","commits":{"nodes":[]},"reviewThreads":{"nodes":[]},` + more + `}`
	}
	closes := func(ns ...int) string {
		var out []string
		for _, n := range ns {
			out = append(out, `{"number":`+strconv.Itoa(n)+`,"repository":{"nameWithOwner":"o/r"}}`)
		}
		return `"closingIssuesReferences":{"nodes":[` + strings.Join(out, ",") + `]}`
	}
	f.can(prsPrefix, `{"data":{"repository":{"pullRequests":{"nodes":[`+
		pr(60, closes(20, 23, 24))+","+pr(61, closes(24))+`]}}}}`)
	drive(t, m, m.ovLoad(false, true))
	m.Update(tea.WindowSizeMsg{Width: 160, Height: 80})
	return m
}

func TestBoardProgressAndSubIssueRows(t *testing.T) {
	m := specBoard(t)
	for name, s := range map[string]string{"screen": screenText(m), "snapshot": m.Snapshot()} {
		t.Run(name, func(t *testing.T) {
			inOrder(t, s, "HIGH · 4", "#20 A spec", "●●○○○○○ 2/7", "#21 Active", "#24 Own PR", "#25 Waiting",
				"LOW · 1", "#31 Orphaned")
			for _, gone := range []string{"#22 Idle", "#23 Shared"} {
				if strings.Contains(s, gone) {
					t.Errorf("inactive sub-issue has a row %q:\n%s", gone, s)
				}
			}
		})
	}
	indent := func(ref string) int {
		for _, l := range strings.Split(screenText(m), "\n") {
			l = strings.TrimPrefix(l, "│")
			if strings.HasPrefix(strings.TrimLeft(l, " "), ref+" ") {
				return len(l) - len(strings.TrimLeft(l, " "))
			}
		}
		t.Fatalf("no row %s:\n%s", ref, screenText(m))
		return 0
	}
	if indent("#21") <= indent("#20") || indent("#31") != indent("#20") {
		t.Errorf("indent: #20 %d, #21 %d, #31 %d", indent("#20"), indent("#21"), indent("#31"))
	}
}

func TestBoardPlanOrderAndWaits(t *testing.T) {
	m := specBoard(t)
	for name, s := range map[string]string{"screen": screenText(m), "snapshot": m.Snapshot()} {
		t.Run(name, func(t *testing.T) {
			inOrder(t, s, "MEDIUM · 3", "#41 First on plan", "next 2", "#70", "#40 Second on plan", "next 3", "waits for the key from ops",
				"#42 Not planned", "waits for #70, #71",
				"Off board", "next 1 · Old name (#99)", "next 4 · tidy the docs", "nobody's wizard · waits for a sign-off")
			off, _, _ := strings.Cut(s[strings.Index(s, "Off board"):], "Upcoming")
			if strings.Contains(off, "Follows") || strings.Contains(off, "first word") || strings.Contains(off, "wizard: keys") || strings.Contains(off, "wizard: dns") {
				t.Errorf("a plan item of a row is off board too:\n%s", s)
			}
		})
	}
}

func TestBoardFitsThePane(t *testing.T) {
	m := specBoard(t)
	for _, w := range []int{60, 80, 140} {
		m.Update(tea.WindowSizeMsg{Width: w, Height: 80})
		view := m.View()
		for _, l := range strings.Split(view, "\n") {
			if ansi.StringWidth(l) > w {
				t.Errorf("%d columns: line of %d: %q", w, ansi.StringWidth(l), ansi.Strip(l))
			}
		}
		row := rowOf(t, ansi.Strip(view), "#20")
		if !strings.Contains(row, "2/7") || strings.Contains(row, "●●○") != (w == 140) {
			t.Errorf("%d columns: row %q", w, row)
		}
	}
}
