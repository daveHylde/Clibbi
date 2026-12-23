package dash

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// someSlots is a status with agents not counted yet.
func someSlots() SlotStatus {
	return slotStatus(`{"spec":{"used":2,"total":5},"agent":{"total":12},"heavy":{"used":1,"total":2},"unfinishedSpecs":{"used":4,"limit":10}}`)
}

func slotStatus(body string) SlotStatus {
	var s SlotStatus
	if err := json.Unmarshal([]byte(body), &s); err != nil {
		panic(err)
	}
	return s
}

func withSlots(t *testing.T, m *Model, s SlotStatus, err error) {
	t.Helper()
	m.SlotCommand = "slots.mts"
	m.slots = func(context.Context, string) (SlotStatus, error) { return s, err }
	drive(t, m, m.slotsLoad())
}

// The dashboard's cards sit side by side on a wide pane and two to a row on a
// narrow one, no line wider than the pane.
func TestDashCardsCollapseOnANarrowPane(t *testing.T) {
	m, _, _ := overviewTest(t)
	withSlots(t, m, someSlots(), nil)
	for _, c := range []struct {
		w       int
		row     []string // cards that share a line
		apart   [2]string
		apartOK bool
	}{
		{100, []string{"SLOTS", "MERGE MODE", "MERGE TRAIN"}, [2]string{}, false},
		{60, []string{"SLOTS", "MERGE MODE"}, [2]string{"MERGE MODE", "MERGE TRAIN"}, true},
		{30, []string{"SLOTS"}, [2]string{"SLOTS", "MERGE MODE"}, true},
	} {
		m.Update(tea.WindowSizeMsg{Width: c.w, Height: 50})
		v := ansi.Strip(m.View())
		for _, l := range strings.Split(v, "\n") {
			if ansi.StringWidth(l) > c.w {
				t.Errorf("w=%d: line wider than the pane: %q", c.w, l)
			}
		}
		if !sameLine(v, c.row...) {
			t.Errorf("w=%d: %v not on one line:\n%s", c.w, c.row, v)
		}
		if c.apartOK && sameLine(v, c.apart[:]...) {
			t.Errorf("w=%d: %v share a line:\n%s", c.w, c.apart, v)
		}
	}
}

func sameLine(s string, words ...string) bool {
	for _, l := range strings.Split(s, "\n") {
		all := true
		for _, w := range words {
			all = all && strings.Contains(l, w)
		}
		if all {
			return true
		}
	}
	return false
}

func TestSlotsCardShowsUsedAndTotalOfEachKind(t *testing.T) {
	m, _, _ := overviewTest(t)
	withSlots(t, m, someSlots(), nil)
	s := screenText(m)
	for _, want := range []string{"SLOTS", "specs      ███░░░░ 2/5", "agents     not counted/12", "heavy      ████░░░ 1/2", "unfinished ███░░░░ 4/10"} {
		if !strings.Contains(s, want) {
			t.Errorf("slots card missing %q:\n%s", want, s)
		}
	}
	for _, gone := range []string{"cpu", "mem ", "usage", "sessions "} {
		if strings.Contains(strings.ToLower(strings.Join(m.slotsCard(), "\n")), gone) {
			t.Errorf("slots card has %q:\n%s", gone, s)
		}
	}
}

func TestSlotsCardSaysWhatIsPausedUnreadableOrNotCounted(t *testing.T) {
	m, _, _ := overviewTest(t)
	withSlots(t, m, slotStatus(`{"spec":{"used":0,"total":0},"agent":{"total":12},"heavy":{"used":null,"total":2},"unfinishedSpecs":{"used":null,"limit":10},"paused":"release freeze until the tag is out"}`), nil)
	s := screenText(m)
	for _, want := range []string{"SLOTS  ▲ paused", "heavy      unreadable/2", "unfinished unreadable/10", "agents     not counted/12", "paused: release", "tag is out"} {
		if !strings.Contains(s, want) {
			t.Errorf("slots card missing %q:\n%s", want, s)
		}
	}
	withSlots(t, m, slotStatus(`{"paused":""}`), nil)
	if s := screenText(m); !strings.Contains(s, "SLOTS  ▲ paused") {
		t.Errorf("a pause with no reason:\n%s", s)
	}
	withSlots(t, m, SlotStatus{}, errors.New("slots: lock: permission denied"))
	if s := screenText(m); !strings.Contains(s, "SLOTS  ✘ error") || !strings.Contains(s, "permission denied") {
		t.Errorf("slots error:\n%s", s)
	}
}

// At 60 columns two cards share a row: every count fits its column whole.
func TestSlotsCardFitsA60ColumnPane(t *testing.T) {
	m, _, _ := overviewTest(t)
	withSlots(t, m, slotStatus(`{"spec":{"used":100,"total":100},"agent":{"total":100},"heavy":{"used":null,"total":100},"unfinishedSpecs":{"used":100,"limit":100}}`), nil)
	m.Update(tea.WindowSizeMsg{Width: 60, Height: 50})
	v := ansi.Strip(m.View())
	for _, l := range strings.Split(v, "\n") {
		if ansi.StringWidth(l) > 60 {
			t.Errorf("line wider than the pane: %q", l)
		}
	}
	for _, want := range []string{"specs      ███████ 100/100", "agents     not counted/100", "heavy      unreadable/100", "unfinished ███████ 100/100"} {
		if !strings.Contains(v, want) {
			t.Errorf("cut or wrapped, missing %q:\n%s", want, v)
		}
	}
}

func TestModeCard(t *testing.T) {
	m, _, _ := overviewTest(t)
	for mode, want := range map[string]string{"all": "queues every ready PR", "none": "every PR comes to you", "odd": "■ odd"} {
		m.ov.doc.MergeMode.Mode, m.ov.doc.MergeMode.SetAt = mode, ""
		m.ovRebuild()
		if s := screenText(m); !strings.Contains(s, want) {
			t.Errorf("mode %s: missing %q:\n%s", mode, want, s)
		}
	}
}

func TestTrainCard(t *testing.T) {
	m, _, _ := overviewTest(t)
	now := time.Date(2026, 12, 19, 22, 0, 0, 0, time.Local)
	m.now = func() time.Time { return now }
	start, stop := now.Add(-time.Hour), now.Add(time.Hour)
	m.ov.train = &nilsson.Train{Running: true, StartedAt: start, StopsAt: stop,
		LastPulled: &nilsson.Event{PR: 39, At: time.Now(), Reason: "CI failing"}}
	m.ov.prs = []gh.OpenPR{{Number: 7, Title: "Auto", AutoMerge: true}}
	m.ovRebuild()
	s := screenText(m)
	for _, want := range []string{"21:00 ████░░░ 23:00", "⇶ 0 queued", "✘ pulled #39 · now: CI failing", "⚠ #7 queued, not in its queue"} {
		if !strings.Contains(s, want) {
			t.Errorf("train card missing %q:\n%s", want, s)
		}
	}
	m.ov.train = &nilsson.Train{Running: true, StartedAt: start}
	m.ovRebuild()
	if s := screenText(m); !strings.Contains(s, "since 21:00") {
		t.Errorf("no start time:\n%s", s)
	}
	m.ov.trainErr = "bad status.json"
	m.ovRebuild()
	if s := screenText(m); !strings.Contains(s, "MERGE TRAIN  ✘ error") || !strings.Contains(s, "bad status.json") ||
		!strings.Contains(s, "⚠ #7 queued, not in its queue") {
		t.Errorf("train error:\n%s", s)
	}
}

// A label that fills the line leaves no room for the kid's title.
func TestTabLineLongLabel(t *testing.T) {
	b := &ovBuilder{w: 20}
	b.tabLine(ovRow{}, agentGlyph("working"), "[3] a label far too long for the pane", &nilsson.Kid{Title: "Search"})
	if l := ansi.Strip(b.rows[0].lines[0]); l != "● [3] a label far t…" || strings.Contains(l, "Search") {
		t.Errorf("tab line = %q", l)
	}
}

func TestKidDesc(t *testing.T) {
	for _, c := range []struct {
		k    *nilsson.Kid
		want string
	}{
		{nil, ""},
		{&nilsson.Kid{Issue: "5"}, "#5"},
		{&nilsson.Kid{Issue: "5", Title: "Search"}, "Search"},
		{&nilsson.Kid{Role: "spec"}, "spec:"},
	} {
		if got := kidDesc(c.k); got != c.want {
			t.Errorf("kidDesc(%+v) = %q, want %q", c.k, got, c.want)
		}
	}
}

func TestBarAndPlural(t *testing.T) {
	if b := ansi.Strip(bar(0.01, 7, okSt)); b != "█░░░░░░" {
		t.Errorf("a sliver shows nothing: %q", b)
	}
	if b := ansi.Strip(bar(2, 7, okSt)); b != "███████" {
		t.Errorf("over full: %q", b)
	}
}
