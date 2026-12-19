package dash

import (
	"strings"
	"testing"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// An open PR that no kid, owners entry, waiting item or the train holds is
// dangling: red, and said so first.
func TestDashMarksDanglingPRs(t *testing.T) {
	m, _, _ := overviewTest(t)
	m.ov.doc.Owners = map[string]string{"45": "lille-gubben"}
	m.ov.doc.Waiting = append(m.ov.doc.Waiting, nilsson.Waiting{Tab: "herr-nilsson-r", What: "merge #46?", PR: 46})
	m.ov.prs = append(m.ov.prs, gh.OpenPR{Number: 44, Title: "Orphan", Author: "x"},
		gh.OpenPR{Number: 45, Title: "Adopted", Author: "x"}, gh.OpenPR{Number: 46, Title: "Asked", Author: "x"})
	m.ovRebuild()
	s := screenText(m)
	for _, want := range []string{
		"! #44 Orphan (x) · dangling: no owner, ready",
		"✔ #45 Adopted (x) · ready, owner lille-gubben",
		"#46 Asked (x) · ready, owner you (waiting)",
		"#43 Fix bug (bob) · CI failing, 1 open threads, owner kid-a",
	} {
		if !strings.Contains(s, want) {
			t.Errorf("board lacks %q:\n%s", want, s)
		}
	}
	if strings.Contains(s, "#42 Add feature (erin) · dangling") {
		t.Errorf("a queued PR (the train's) shows as dangling:\n%s", s)
	}
	m.ov.doc = nil
	m.ovRebuild()
	if s := screenText(m); strings.Contains(s, "dangling") {
		t.Errorf("without the curated JSON nothing can be called dangling:\n%s", s)
	}
}

// A subagent worker has no tab; the board says it is a subagent.
func TestDashShowsSubagentWorkers(t *testing.T) {
	m, _, _ := overviewTest(t)
	m.ov.doc.Kids = append(m.ov.doc.Kids, nilsson.Kid{Name: "impl-7", Kind: "subagent", ID: "a1b2", Issue: 7, State: "working", PR: 48})
	m.ovRebuild()
	if s := screenText(m); !strings.Contains(s, "impl-7 (subagent) · #7 · working · PR #48") {
		t.Errorf("subagent row missing:\n%s", s)
	}
}

// e, x and t are work orders to lille-gubben; M and a go to herr-nilsson, the
// one agent the user talks to; N is gone.
func TestDashKeysRouting(t *testing.T) {
	m, _, h := overviewTest(t)
	selectRow(t, m, "approve the schema")
	key(t, m, "a")
	key(t, m, "yes")
	key(t, m, "ctrl+s")
	if !h.has("agent prompt herr-nilsson-r user answers ▶ kid-a: approve the schema") {
		t.Errorf("a did not reach herr-nilsson: %v", h.calls)
	}
	for _, a := range actions {
		if a.key == "N" {
			t.Errorf("N is still a key: %+v", a.label)
		}
	}
	m.cur = -1
	key(t, m, "N")
	if m.modal != nil {
		t.Error("N opened something")
	}
}

func TestReminderPingsTheTopItemEveryIntervalAtMostOncePerMinute(t *testing.T) {
	t0 := time.Date(2026, 12, 19, 10, 0, 0, 0, time.UTC)
	now := t0
	r := &Reminder{Every: 2 * time.Hour, Now: func() time.Time { return now }}
	a := nilsson.Waiting{Tab: "herr-nilsson-r", What: "decide A", Since: t0}
	b := nilsson.Waiting{Tab: "herr-nilsson-r", What: "decide B", Since: t0.Add(-3 * time.Hour)}
	if r.Due(a) {
		t.Fatal("pinged about a fresh item: herr-nilsson pinged when it arose")
	}
	now = t0.Add(119 * time.Minute)
	if r.Due(a) {
		t.Fatal("pinged before the interval")
	}
	now = t0.Add(2 * time.Hour)
	if !r.Due(a) {
		t.Fatal("no ping after the interval")
	}
	if r.Due(a) {
		t.Fatal("pinged twice for one interval")
	}
	// B is overdue but A was pinged just now: no second ping within a minute.
	now = now.Add(30 * time.Second)
	if r.Due(b) {
		t.Fatal("two pings within a minute")
	}
	now = now.Add(31 * time.Second)
	if !r.Due(b) {
		t.Fatal("an overdue item was not pinged after the minute")
	}
	now = now.Add(4 * time.Hour)
	if !r.Due(a) {
		t.Fatal("A was not pinged again after another interval")
	}
	if (&Reminder{Every: 0}).Due(b) || (*Reminder)(nil).Due(b) {
		t.Fatal("a reminder that is off pinged")
	}
}

// The tick pings about the first waiting item only, with herr-nilsson's pane
// as the place, and never once per item.
func TestDashTickRemindsAboutTheTopItemOnly(t *testing.T) {
	m, _, h := overviewTest(t)
	now := time.Now().Add(3 * time.Hour)
	m.Remind = &Reminder{Every: 2 * time.Hour, Now: func() time.Time { return now }}
	m.ov.doc.Waiting = []nilsson.Waiting{
		{Tab: "herr-nilsson-r", What: "decide A", Since: time.Now()},
		{Tab: "kid-a", What: "decide B", Since: time.Now()},
	}
	drive(t, m, m.remindCmd())
	if !h.has("notification show herr-nilsson-r: 2 waiting on you --body Go to herr-nilsson-r's pane: decide A --sound request") {
		t.Errorf("no reminder for the top item: %v", h.calls)
	}
	if h.has("notification show herr-nilsson-r: 2 waiting on you --body Go to herr-nilsson-r's pane: decide B") {
		t.Errorf("reminded about an item that is not first: %v", h.calls)
	}
	n := len(h.calls)
	drive(t, m, m.remindCmd())
	if len(h.calls) != n {
		t.Errorf("pinged again at once: %v", h.calls[n:])
	}
}

func TestSnapshotPrintsTheBoardAsText(t *testing.T) {
	m, f, h := overviewTest(t)
	s := Snapshot(gh.New(f, "o/r"), "o/r", m.ov.path, nilsson.Herdr{Run: h.run})
	for _, want := range []string{
		"tingfinn · o/r · herr-nilsson-r",
		"merge mode: safe-only",
		"Waiting on you", "▶ [2] kid-a: approve the schema",
		"Tabs", "● [2] kid-a · working · #5 Overview tab · working · PR #43",
		"Open PRs", "✘ #43 Fix bug (bob) · CI failing, 1 open threads, owner kid-a",
		"Merge train", "1. #42 Add feature", "Needs triage", "#9 Untriaged thing",
	} {
		if !strings.Contains(s, want) {
			t.Errorf("snapshot lacks %q:\n%s", want, s)
		}
	}
	if strings.Contains(s, "\x1b") || strings.Contains(s, "╭") {
		t.Errorf("snapshot is not plain text:\n%q", s)
	}
}

// Messages follow the org chart: no key messages a kid or an implementation
// session directly.
func TestDashHasNoKeyThatMessagesAKid(t *testing.T) {
	m, _, h := overviewTest(t)
	for _, a := range actions {
		if a.key == "m" {
			t.Errorf("m is still a key: %s", a.label)
		}
	}
	selectRow(t, m, "[2] kid-a · working")
	key(t, m, "m")
	if m.modal != nil || h.has("agent prompt kid-a") {
		t.Errorf("m reached the kid: %v", h.calls)
	}
}

// Spec and implementation sessions say so, so the user sees which is which.
func TestDashShowsSessionRoles(t *testing.T) {
	m, _, _ := overviewTest(t)
	m.ov.doc.Kids = append(m.ov.doc.Kids,
		nilsson.Kid{Name: "grill-dark-mode", Role: "spec", State: "grilling"},
		nilsson.Kid{Name: "spec12-owner", Role: "implementation", Issue: 12, Title: "Dark mode", State: "working", PR: 50})
	m.ovRebuild()
	s := screenText(m)
	for _, want := range []string{"grill-dark-mode (no tab) · spec session · grilling",
		"spec12-owner (no tab) · implementation · #12 Dark mode · working · PR #50"} {
		if !strings.Contains(s, want) {
			t.Errorf("board lacks %q:\n%s", want, s)
		}
	}
}
