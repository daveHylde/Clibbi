package dash

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// waitingBoard is overviewTest's board with more tabs in the repo's workspace
// and a fake attention that prints sessions, a JSON array.
func waitingBoard(t *testing.T, sessions string) (*Model, *fakeHerdr) {
	t.Helper()
	m, _, h := overviewTest(t)
	m.herdr = nilsson.Herdr{Run: func(cx context.Context, args ...string) ([]byte, error) {
		if strings.Join(args, " ") == "tab list --workspace w" {
			return []byte(`{"result":{"tabs":[{"tab_id":"w:t1","label":"[1] herr-nilsson-r","agent_status":"idle"},` +
				`{"tab_id":"w:t2","label":"[2] kid-a","agent_status":"idle"},` +
				`{"tab_id":"w:t3","label":"[3] kid-b","agent_status":"idle"},` +
				`{"tab_id":"w:t4","label":"[4] kid-c","agent_status":"idle"}]}}`), nil
		}
		return h.run(cx, args...)
	}}
	m.AttentionScript = fakeAttention(t, "cat <<'END'\n"+sessions+"\nEND")
	reread(t, m)
	return m, h
}

// fakeAttention writes an attention that answers --json with the shell body.
func fakeAttention(t *testing.T, body string) string {
	t.Helper()
	script := filepath.Join(t.TempDir(), "attention")
	if err := os.WriteFile(script, []byte("#!/bin/sh\n[ \"$1\" = --json ] || exit 2\n"+body+"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	return script
}

// reread does what r does: every file and live load again.
func reread(t *testing.T, m *Model) {
	t.Helper()
	key(t, m, "r")
}

// waits is a session as attention lists it, waiting since ago.
func waits(name, workspace, tab, kind, about string, ago time.Duration) string {
	return fmt.Sprintf(`{"name":%q,"workspace":%q,"tab":%q,"pane":%q,"since":%d,"kind":%q,"about":%q}`,
		name, workspace, tab, tab+"p", time.Now().Add(-ago).Unix(), kind, about)
}

func list(sessions ...string) string { return "[" + strings.Join(sessions, ",") + "]" }

// both is the screen and the snapshot, each of which must pass.
func both(m *Model) map[string]string {
	screen := screenText(m)
	return map[string]string{"screen": screen, "snapshot": m.Snapshot()}
}

func TestWaitingShowsADetectedSession(t *testing.T) {
	m, h := waitingBoard(t, list(waits("kid-b", "w", "w:t3", "question", "Which colour?", 5*time.Minute)))
	for where, s := range both(m) {
		inOrder(t, s, "Waiting on you", "▶ [2] kid-a: approve the schema", "▶ [3] kid-b: Which colour?", "question · waited 5m")
		if where == "screen" && !strings.Contains(s, "▶ Waiting on you · 2") {
			t.Errorf("heading does not count the session:\n%s", s)
		}
	}
	selectRow(t, m, "Which colour?")
	drive(t, m, m.ovEnter())
	if !h.has("tab focus w:t3") {
		t.Errorf("enter did not focus the session's tab: %v", h.calls)
	}
}

// The item's session is in its tab, so the two are one row with the item's
// text; the others follow, the longest wait first. herr-nilsson's queue wait is
// the item's; another repo's session is not this board's.
func TestWaitingMergesAndOrders(t *testing.T) {
	m, _ := waitingBoard(t, list(
		waits("kid-c", "w", "w:t4", "ended", "Shall I go on?", time.Minute),
		waits("kid-a", "w", "w:t2", "question", "the session's own words", 2*time.Hour),
		waits("herr-nilsson-r", "w", "w:t1", "queue", "approve the schema", time.Hour),
		waits("kid-b", "w", "w:t3", "permission", "permission to use Bash", time.Hour),
		waits("elsewhere", "v", "v:t1", "question", "another repo's question", 3*time.Hour),
	))
	for where, s := range both(m) {
		inOrder(t, s, "▶ [2] kid-a: approve the schema", "▶ [3] kid-b: permission to use Bash", "▶ [4] kid-c: Shall I go on?")
		for _, gone := range []string{"the session's own words", "another repo", "elsewhere", "▶ [1] herr-nilsson-r"} {
			if strings.Contains(s, gone) {
				t.Errorf("%s shows %q:\n%s", where, gone, s)
			}
		}
		if where == "screen" && !strings.Contains(s, "▶ Waiting on you · 3") {
			t.Errorf("heading does not count three:\n%s", s)
		}
	}
}

// herr-nilsson puts the top item to the user on a card, which blocks its tab:
// still the item's row alone. A permission dialog is a wait of its own.
func TestWaitingHerrNilssonsCardIsTheItems(t *testing.T) {
	for kind, want := range map[string]int{"question": 1, "permission": 2} {
		m, _ := waitingBoard(t, list(waits("herr-nilsson-r", "w", "w:t1", kind, "its own words", time.Minute)))
		m.ov.tabs[""][0].Status = "blocked"
		m.ovRebuild()
		s := screenText(m)
		if !strings.Contains(s, fmt.Sprintf("▶ Waiting on you · %d", want)) || strings.Contains(s, "▶ [1] herr-nilsson-r") != (want == 2) {
			t.Errorf("%s: want %d rows:\n%s", kind, want, s)
		}
	}
}

// attention costs more than herdr's tabs, so it runs on fewer ticks.
func TestAttentionRunsEveryFifteenTicks(t *testing.T) {
	m, _ := waitingBoard(t, "[]")
	runs := 0
	for range 30 {
		m.ov.ticks++
		m.ov.busyAttn = false
		m.ovLoad(m.ov.ticks%ovLocalEvery == 0, m.ov.ticks%ovSlowEvery == 0)
		if m.ov.busyAttn {
			runs++
		}
	}
	if runs != 2 {
		t.Errorf("attention ran %d times in 30 ticks, want 2", runs)
	}
}

// With nothing in the queue's list, herr-nilsson's queue wait is all there is
// to show of it.
func TestWaitingShowsAnUnlistedQueueWait(t *testing.T) {
	m, _ := waitingBoard(t, list(waits("herr-nilsson-r", "w", "w:t1", "queue", "an item in the queue", time.Hour)))
	m.ov.decisions = ""
	reread(t, m)
	if s := screenText(m); !strings.Contains(s, "▶ [1] herr-nilsson-r: an item in the queue") {
		t.Errorf("queue wait not shown:\n%s", s)
	}
}

// A blocked tab attention lists has its one row, with what attention says.
func TestWaitingBlockedTabHasOneRow(t *testing.T) {
	m, _ := waitingBoard(t, list(waits("reviewer", "w", "w:t3", "permission", "a dialog is open", time.Minute)))
	m.ov.tabs[""][2].Status = "blocked"
	m.ovRebuild()
	s := screenText(m)
	if !strings.Contains(s, "▶ [3] kid-b · reviewer: a dialog is open") || strings.Contains(s, "blocked, waits on you") ||
		!strings.Contains(s, "▶ Waiting on you · 2") {
		t.Errorf("want one row for the blocked tab:\n%s", s)
	}
}

func TestWaitingWhenAttentionFails(t *testing.T) {
	m, _ := waitingBoard(t, list(waits("kid-b", "w", "w:t3", "question", "Which colour?", time.Minute)))
	m.AttentionScript = fakeAttention(t, "echo 'herdr agent list failed' >&2; exit 1")
	reread(t, m)
	for where, s := range both(m) {
		if !strings.Contains(s, "attention failed: exit status 1: herdr agent list failed") {
			t.Errorf("%s does not say attention failed:\n%s", where, s)
		}
		if !strings.Contains(s, "▶ [2] kid-a: approve the schema") || !strings.Contains(s, "Waiting on you") || strings.Contains(s, "Which colour?") {
			t.Errorf("%s does not show the queue as before:\n%s", where, s)
		}
	}
	if !strings.Contains(ansi.Strip(m.statusLine()), "attention failed") {
		t.Errorf("status line = %q", m.statusLine())
	}
}

func TestWaitingFitsThePane(t *testing.T) {
	long := strings.Repeat("a very long question ", 8) + strings.Repeat("x", 150)
	m, _ := waitingBoard(t, list(waits("an-agent-with-a-very-long-name-"+strings.Repeat("n", 60), "w", "w:t3", "question", long, time.Minute)))
	broken := fakeAttention(t, "echo '"+long+"' >&2; exit 1")
	for _, script := range []string{m.AttentionScript, broken} {
		m.AttentionScript = script
		reread(t, m)
		for _, w := range []int{60, 80, 140} {
			m.Update(tea.WindowSizeMsg{Width: w, Height: 60})
			for _, l := range strings.Split(m.View(), "\n") {
				if got := ansi.StringWidth(l); got > w {
					t.Errorf("width %d: %d columns: %q", w, got, ansi.Strip(l))
				}
			}
		}
	}
}
