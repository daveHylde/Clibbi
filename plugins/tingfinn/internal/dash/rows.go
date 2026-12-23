package dash

import (
	"fmt"
	"slices"
	"sort"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// The board: one repo at a glance. Its two curated files give what only their
// writers know: herr-nilsson's decisions file (--decisions: goal, merge mode,
// waiting on you, plan, adopted sessions) and the dispatcher's sessions file
// (--sessions: sessions, PR owners). Everything else is read live: herdr tabs, open PRs, the merge train's
// status.json and needs-triage issues.

// Refresh cadence: files are checked every tick and redraw on change; herdr
// on this machine every ovLocalEvery ticks, attention, which takes about half a
// second of CPU, every ovAttnEvery, other machines and GitHub every ovSlowEvery.
const (
	ovTick       = time.Second
	ovLocalEvery = 5
	ovAttnEvery  = 15 // a multiple of ovLocalEvery
	ovSlowEvery  = 30
)

type ovState struct {
	decisions  string // herr-nilsson's decisions file; "" = none
	sessions   string // the dispatcher's sessions file; "" = none
	doc        *nilsson.Doc
	docErr     string
	docStamp   string
	trainPath  string
	train      *nilsson.Train
	trainErr   string
	trainStamp string

	slotStatus *SlotStatus // the slot command's last answer
	slotErr    string      // or why it failed
	busySlots  bool

	waiters  []nilsson.Session // who attention last listed
	attnErr  string
	busyAttn bool

	tabs     map[string][]nilsson.Tab // by machine label, "" = this machine
	herdrErr map[string]string        // by machine label; "machines" = the machine list
	prs      []gh.OpenPR
	prsErr   string
	issues   []tracker.Issue // the open issues as last read; nil until then
	warning  string          // what that read lacked (no project, no scope)
	issueErr string
	notice   string          // what a noticed source says
	closed   []tracker.Issue // those closed within closedWindow
	slowAt   time.Time       // last GitHub/remote load started

	ticks                         int
	busyLocal, busyRemote, busyGH bool
	top                           int // first visible line
}

// ovRow is one entry of the Overview: pre-rendered lines and what acting on
// it targets. Rows without sel are headers and notes.
type ovRow struct {
	lines   []string
	sel     bool
	key     string
	tab     *nilsson.Tab     // place to act: enter focuses it
	agent   string           // kid to message
	machine string           // the kid's machine
	pr      int              // PR row
	queued  bool             // the PR is queued: auto-merge on or in the train's queue
	issue   tracker.Ref      // the issue of a board row
	url     string           // that issue's page
	wait    *nilsson.Waiting // waiting-on-you row
	head    bool             // a section header
}

// hasBoard reports whether tingfinn was given a board file to read.
func (m *Model) hasBoard() bool { return m.ov.decisions != "" || m.ov.sessions != "" }

// ovFiles re-reads the board files and the train's status.json when their
// stamps changed (or always with force) and reports whether any did. A board
// file that does not exist reads as empty.
func (m *Model) ovFiles(force bool) bool {
	changed := false
	if m.hasBoard() {
		if s := nilsson.Stamp(m.ov.decisions) + "|" + nilsson.Stamp(m.ov.sessions); force || s != m.ov.docStamp {
			m.ov.docStamp, changed = s, true
			m.ov.doc, m.ov.docErr = nil, ""
			d, err := nilsson.LoadBoard(m.ov.decisions, m.ov.sessions)
			if err != nil {
				m.ov.docErr = oneLine(err.Error())
			} else {
				m.ov.doc = &d
			}
		}
	}
	if s := nilsson.Stamp(m.ov.trainPath); force || s != m.ov.trainStamp || m.ov.train != nil && m.ov.train.Running {
		// A running train is re-read every tick: its process may have died.
		was := m.ov.train
		m.ov.trainStamp = s
		t, ok, err := nilsson.LoadTrain(m.ov.trainPath)
		m.ov.train, m.ov.trainErr = nil, ""
		switch {
		case err != nil:
			m.ov.trainErr = oneLine(err.Error())
		case ok:
			m.ov.train = &t
		}
		changed = changed || force || was == nil || m.ov.train == nil || was.UpdatedAt != t.UpdatedAt || was.Running != t.Running
	}
	return changed
}

// ovLoad starts the live loads: herdr on this machine (local), and herdr on
// other machines plus GitHub (slow). A load still running is not doubled.
func (m *Model) ovLoad(local, slow bool) tea.Cmd {
	var cmds []tea.Cmd
	h, repo, c, src := m.herdr, m.repo, m.c, m.src
	since := m.now().Add(-closedWindow)
	if local && !m.ov.busyLocal {
		m.ov.busyLocal = true
		cmds = append(cmds, func() tea.Msg {
			cx, cancel := ctx()
			defer cancel()
			tabs, err := h.Tabs(cx, "", repo)
			return applyMsg(func(m *Model) tea.Cmd {
				m.ov.busyLocal = false
				m.ovSetTabs("", tabs, err)
				return nil
			})
		})
	}
	if slow || local && m.ov.ticks%ovAttnEvery == 0 {
		cmds = append(cmds, m.attentionLoad())
	}
	if slow {
		m.ov.slowAt = time.Now()
	}
	if slow && !m.ov.busyRemote {
		m.ov.busyRemote = true
		cmds = append(cmds, func() tea.Msg {
			cx, cancel := ctx()
			defer cancel()
			ms, err := h.Machines(cx)
			got := map[string][]nilsson.Tab{}
			errs := map[string]error{}
			for _, mc := range ms {
				got[mc], errs[mc] = h.Tabs(cx, mc, repo)
			}
			return applyMsg(func(m *Model) tea.Cmd {
				m.ov.busyRemote = false
				for mc := range m.ov.tabs {
					if _, ok := got[mc]; !ok && mc != "" {
						delete(m.ov.tabs, mc)
					}
				}
				for mc := range m.ov.herdrErr {
					if _, ok := got[mc]; !ok && mc != "" && mc != "machines" {
						delete(m.ov.herdrErr, mc)
					}
				}
				m.ovSetErr("machines", err)
				for mc, tabs := range got {
					m.ovSetTabs(mc, tabs, errs[mc])
				}
				m.ovRebuild()
				return nil
			})
		})
	}
	if slow {
		cmds = append(cmds, m.slotsLoad())
	}
	if slow && !m.ov.busyGH {
		m.ov.busyGH = true
		cmds = append(cmds, func() tea.Msg {
			cx, cancel := ctx()
			defer cancel()
			prs, err := c.OpenPRs(cx)
			issues, warning, ierr := src.List(cx, "")
			closed, cerr := src.Closed(cx, since)
			var notice string
			if n, ok := src.(noticed); ok {
				notice = n.Notice()
			}
			return applyMsg(func(m *Model) tea.Cmd {
				m.ov.busyGH = false
				m.ov.prsErr = ""
				if err != nil {
					m.ov.prsErr = oneLine(err.Error())
				} else {
					m.ov.prs = prs
				}
				// A failed read keeps what the last one showed.
				m.ov.issueErr, m.ov.notice = "", notice
				if ierr != nil {
					m.ov.issueErr = oneLine(ierr.Error())
				} else {
					m.ov.issues, m.ov.warning = issues, warning
				}
				if cerr != nil {
					m.ov.issueErr = oneLine(cerr.Error())
				} else {
					m.ov.closed = closed
				}
				m.ovRebuild()
				return nil
			})
		})
	}
	return tea.Batch(cmds...)
}

func (m *Model) ovSetTabs(machine string, tabs []nilsson.Tab, err error) {
	if m.ov.tabs == nil {
		m.ov.tabs = map[string][]nilsson.Tab{}
	}
	m.ovSetErr(machine, err)
	if err == nil {
		m.ov.tabs[machine] = tabs
	}
	m.ovRebuild()
}

// ovSetErr records herdr's error for key (a machine label), or clears it.
func (m *Model) ovSetErr(key string, err error) {
	if err == nil {
		delete(m.ov.herdrErr, key)
		return
	}
	if m.ov.herdrErr == nil {
		m.ov.herdrErr = map[string]string{}
	}
	m.ov.herdrErr[key] = oneLine(err.Error())
}

// prOwner names who holds open PR n on the board files, in the merge train's
// order (as ownerTeller): the sessions file's kid listing it, its owners entry,
// an adopted session listing it, herr-nilsson by name in owners; then a
// waiting item about it, or the merge train when it is queued. "" when nobody
// does: the PR dangles.
func (m *Model) prOwner(n int, queued, held bool) string {
	d := m.ov.doc
	if d == nil {
		return ""
	}
	kid := func(adopted bool) string {
		for _, k := range d.Kids {
			if k.Adopted == adopted && k.PR == n && k.Name != "" {
				return k.Name
			}
		}
		return ""
	}
	o := d.Owners[n]
	for _, who := range []string{kid(false), o, kid(true)} {
		if who != "" && who != "herr-nilsson" {
			return who
		}
	}
	if o != "" {
		return o
	}
	for _, w := range d.Waiting {
		if w.PR == n {
			return "waiting on you"
		}
	}
	if held {
		return "verification"
	}
	if queued {
		return "merge train"
	}
	return ""
}

// onTrain reports whether PR n is in the merge train's queue, running or not.
func (m *Model) onTrain(n int) bool {
	t := m.ov.train
	if t == nil {
		return false
	}
	for _, c := range t.Queue {
		if c.PR == n {
			return true
		}
	}
	return false
}

type ovBuilder struct {
	rows []ovRow
	w    int
}

func (b *ovBuilder) head(s string) { b.headSt(s, titleSt) }

// headSt is a section header in st.
func (b *ovBuilder) headSt(s string, st lipgloss.Style) {
	if len(b.rows) > 0 {
		b.rows = append(b.rows, ovRow{lines: []string{""}, key: "gap:" + s})
	}
	b.rows = append(b.rows, ovRow{lines: []string{st.Render(s)}, key: "head:" + s, head: true})
}

// item adds a selectable entry: text wrapped, then each note wrapped and
// indented below it.
func (b *ovBuilder) item(r ovRow, text string, notes ...string) {
	b.iconItem(r, glyph{}, text, notes...)
}

// glyph is a one-column state mark in its colour; the zero glyph is a blank.
type glyph struct {
	mark string
	st   lipgloss.Style
}

// iconItem is item with g in front of its first line.
func (b *ovBuilder) iconItem(r ovRow, g glyph, text string, notes ...string) {
	r.sel = true
	r.lines = wrapLines(text, b.w, "  ", "  ", plain)
	if g.mark != "" {
		r.lines[0] = g.st.Render(g.mark) + " " + strings.TrimPrefix(r.lines[0], "  ")
	}
	for _, n := range notes {
		if n != "" {
			r.lines = append(r.lines, wrapLines(n, b.w, "    ", "    ", dim)...)
		}
	}
	b.rows = append(b.rows, r)
}

// oneLine is a selectable entry kept to one line: g, then text cut to fit.
func (b *ovBuilder) oneLine(r ovRow, g glyph, text string) {
	r.sel = true
	r.lines = []string{g.st.Render(g.mark) + " " + ansi.Truncate(clean1(text), max(4, b.w-2), "…")}
	b.rows = append(b.rows, r)
}

func (b *ovBuilder) line(key, text string, st lipgloss.Style) {
	b.rows = append(b.rows, ovRow{lines: wrapLines(text, b.w, "", "  ", st), key: key})
}

// wrapLines wraps untrusted text s to w columns with first/rest indents.
func wrapLines(s string, w int, first, rest string, st lipgloss.Style) []string {
	s = clean1(s)
	ww := max(4, w-ansi.StringWidth(rest))
	parts := strings.Split(ansi.Wrap(s, ww, ""), "\n")
	out := make([]string, len(parts))
	for i, p := range parts {
		ind := rest
		if i == 0 {
			ind = first
		}
		out[i] = ind + st.Render(p)
	}
	return out
}

// ovRows builds the board at width w: for the screen, or with snap for the
// snapshot's Markdown, which keeps the slots and merge mode lines, each
// kid's state, PR and next step, and the merge train section that the screen
// shows as its dashboard.
func (m *Model) ovRows(w int, snap bool) []ovRow {
	b := &ovBuilder{w: w}
	d := m.ov.doc
	// 0. Slots; on the screen, the dashboard
	if snap {
		m.slotsRows(b)
	} else {
		m.dashRows(b)
	}

	// 1. Merge mode
	switch {
	case m.ov.docErr != "":
		b.line("doc-err", m.ov.docErr, errSt)
	case d == nil:
	case !snap: // on the dashboard
	default:
		if d.Goal != "" {
			b.line("goal", "goal: "+d.Goal, dim)
		}
		mode := "merge mode: " + orDash(d.MergeMode.Mode)
		if d.MergeMode.SetAt != "" {
			mode += " (set " + d.MergeMode.SetAt + ")"
		}
		b.line("mode", mode, dim)
	}

	// 2. Waiting on you: the decisions file's items, in its order, then the
	// sessions attention detects, then what only herdr's tabs show.
	var waiting []nilsson.Waiting
	if d != nil {
		waiting = d.Waiting
	}
	tabs := make([]*nilsson.Tab, len(waiting))
	covered := map[string]bool{} // this machine's tabs that already have a row
	for i, wt := range waiting {
		tabs[i] = m.findTab(wt.Machine, wt.Tab)
		if tabs[i] != nil && wt.Machine == "" {
			covered[tabs[i].ID] = true
		}
	}
	sessions := m.detectedWaiting(len(waiting), covered)
	for _, s := range sessions {
		covered[s.tab.ID] = true
	}
	live := slices.DeleteFunc(m.liveWaiting(waiting), func(l liveWait) bool {
		return l.wait.Machine == "" && covered[l.tab.ID]
	})
	n := len(waiting) + len(sessions) + len(live)
	// Only the screen has a status line to say that attention failed.
	failed := snap && m.ov.attnErr != ""
	if d != nil || n > 0 || failed {
		if n > 0 && !snap {
			b.headSt(fmt.Sprintf("▶ Waiting on you · %d", n), waitSt)
		} else {
			b.head("Waiting on you")
		}
		if failed {
			b.line("attention-err", m.ov.attnErr, errSt)
		}
		if n == 0 {
			b.line("wait-none", "nothing waits on you", okSt)
		}
		for i := range waiting {
			wt := waiting[i]
			t := tabs[i]
			place := wt.Tab
			if t != nil {
				place = fmt.Sprintf("[%d] %s", t.Pos, t.Label)
			} else {
				place += " (no live tab)"
			}
			if wt.Machine != "" {
				place = wt.Machine + " " + place
			}
			note := wt.Unblocks
			if !wt.Since.IsZero() {
				note = strings.TrimPrefix(note+" · waited "+relTime(wt.Since), " · ")
			}
			if wt.Mail != "" {
				note = strings.TrimPrefix(note+" · from mail: "+wt.Mail, " · ")
			}
			b.item(ovRow{key: fmt.Sprintf("wait:%s:%s:%s", wt.Machine, wt.Tab, wt.What), tab: t, wait: &wt},
				"▶ "+place+": "+wt.What, note)
		}
		for _, s := range sessions {
			b.item(ovRow{key: "session:" + s.Pane, tab: &s.tab}, "▶ "+s.place()+": "+s.About,
				s.Kind+" · waited "+relTime(time.Unix(s.Since, 0)))
		}
		for i := range live {
			lw := live[i]
			place := fmt.Sprintf("[%d] %s", lw.tab.Pos, lw.tab.Label)
			if lw.wait.Machine != "" {
				place = lw.wait.Machine + " " + place
			}
			b.item(ovRow{key: "live-wait:" + lw.wait.Machine + ":" + lw.tab.ID, tab: lw.tab, wait: &lw.wait, machine: lw.wait.Machine},
				"▶ "+place+": "+lw.wait.What, "live from herdr; not on the decisions file yet")
		}
	}

	// 3. The issues, grouped by priority, then what belongs to none of them
	m.boardRows(b, snap)

	// The snapshot also lists the plan and upcoming items in full.
	if snap {
		m.aheadRows(b)
		m.trainRows(b)
	}
	return b.rows
}

// findTab is the tab on machine labelled label, else running an agent called it
// (pi renames a tab after its session title); nil when none is.
func (m *Model) findTab(machine, label string) *nilsson.Tab {
	for _, t := range m.ov.tabs[machine] {
		if strings.EqualFold(t.Label, label) {
			return &t
		}
	}
	for _, t := range m.ov.tabs[machine] {
		for _, a := range t.Agents {
			if strings.EqualFold(a, label) {
				return &t
			}
		}
	}
	return nil
}

// aheadRows lists the upcoming items and the plan's steps in full.
func (m *Model) aheadRows(b *ovBuilder) {
	d := m.ov.doc
	if d == nil {
		return
	}
	if len(d.Upcoming) > 0 {
		b.head("Upcoming")
		for i, u := range d.Upcoming {
			s := u.What
			if u.WaitsFor != "" {
				s += " · waits for " + u.WaitsFor
			}
			b.line(fmt.Sprintf("upcoming:%d", i), s, plain)
		}
	}
	if len(d.Plan) > 0 {
		b.head("Plan ahead")
		for i, p := range d.Plan {
			s := fmt.Sprintf("%d. %s", i+1, p.Item)
			if len(p.ParallelWith) > 0 {
				s += " (parallel with " + strings.Join(p.ParallelWith, ", ") + ")"
			}
			b.line(fmt.Sprintf("plan:%d", i), s, plain)
		}
	}
}

type liveWait struct {
	tab  *nilsson.Tab
	wait nilsson.Waiting
}

// liveWaiting is what herdr shows waiting on the user that listed does not
// name by tab: tabs whose agent is blocked, and open wizard tabs.
func (m *Model) liveWaiting(listed []nilsson.Waiting) []liveWait {
	named := map[string]bool{}
	for _, w := range listed {
		named[w.Machine+"\x00"+strings.ToLower(w.Tab)] = true
	}
	machines := make([]string, 0, len(m.ov.tabs))
	for mc := range m.ov.tabs {
		machines = append(machines, mc)
	}
	sort.Strings(machines)
	var out []liveWait
	for _, mc := range machines {
		for _, t := range m.ov.tabs[mc] {
			if named[mc+"\x00"+strings.ToLower(t.Label)] {
				continue
			}
			var what string
			switch {
			case isWizardTab(t.Label):
				what = "run the wizard"
			case t.Status == "blocked":
				what = "blocked, waits on you"
				if len(t.Agents) > 0 {
					what = t.Agents[0] + " is " + what
				}
			default:
				continue
			}
			t := t
			out = append(out, liveWait{tab: &t, wait: nilsson.Waiting{Machine: mc, Tab: t.Label, What: what}})
		}
	}
	return out
}

// isWizardTab reports whether label is a tab opened for the user's own steps
// ("wizard: <slug>" or "you: <task>").
func isWizardTab(label string) bool {
	l := strings.ToLower(label)
	return strings.HasPrefix(l, "wizard:") || strings.HasPrefix(l, "you:")
}

func (m *Model) trainRows(b *ovBuilder) {
	t := m.ov.train
	b.head("Merge train")
	defer m.offTrainRows(b)
	switch {
	case m.ov.trainErr != "":
		b.line("train-err", m.ov.trainErr, errSt)
		return
	case t == nil:
		b.line("train-none", "no merge train has run for this repo", dim)
		return
	}
	state := "stopped"
	st := warnSt
	if t.Running {
		state, st = "running", okSt
		if !t.StartedAt.IsZero() {
			state += " since " + t.StartedAt.Local().Format("15:04")
		}
		if !t.StopsAt.IsZero() {
			state += " · stops " + t.StopsAt.Local().Format("15:04")
		}
	}
	if !t.UpdatedAt.IsZero() {
		state += " · updated " + relTime(t.UpdatedAt)
	}
	b.line("train-state", state, st)
	if len(t.Queue) == 0 {
		b.line("train-empty", "nothing queued", dim)
	}
	for i, c := range t.Queue {
		b.item(ovRow{key: fmt.Sprintf("car:%d", c.PR), pr: c.PR, queued: true},
			fmt.Sprintf("%d. #%d %s", i+1, c.PR, c.Title), carState(c))
	}
	if t.Next != 0 {
		b.line("train-next", fmt.Sprintf("next to land: #%d", t.Next), plain)
	}
	if e := t.LastMerged; e != nil {
		b.line("train-merged", fmt.Sprintf("last merged: #%d · %s", e.PR, relTime(e.At)), dim)
	}
	if e := t.LastPulled; e != nil {
		s := fmt.Sprintf("last pulled: #%d · %s", e.PR, relTime(e.At))
		if e.Reason != "" {
			s += ": " + e.Reason
		}
		b.line("train-pulled", s, dim)
	}
}

// offTrainRows lists open PRs with auto-merge on that the train's queue lacks.
func (m *Model) offTrainRows(b *ovBuilder) {
	why := "queued, train not running"
	if m.ov.train != nil && m.ov.train.Running {
		why = "queued, not in the train's queue"
	}
	for _, p := range m.ov.prs {
		if p.AutoMerge && !m.onTrain(p.Number) {
			b.item(ovRow{key: fmt.Sprintf("auto:%d", p.Number), pr: p.Number, queued: true},
				fmt.Sprintf("#%d %s · %s", p.Number, p.Title, why))
		}
	}
}

func kidLine(k nilsson.Kid) string {
	var parts []string
	switch {
	case k.Role == "spec":
		parts = append(parts, "spec session")
	case k.Adopted:
		parts = append(parts, "adopted")
	}
	if k.Issue != "" {
		parts = append(parts, strings.TrimSpace(refText(k.Issue)+" "+k.Title))
	} else if k.Title != "" {
		parts = append(parts, k.Title)
	}
	if k.State != "" {
		parts = append(parts, k.State)
	}

	if k.PR != 0 {
		parts = append(parts, fmt.Sprintf("PR #%d", k.PR))
	}
	return strings.Join(parts, " · ")
}

func kidNote(k nilsson.Kid) string {
	switch {
	case k.Asks != "" && k.Next != "":
		return k.Asks + " → next: " + k.Next
	case k.Next != "":
		return "next: " + k.Next
	}
	return k.Asks
}

func prStates(p gh.OpenPR, queued bool) []string {
	var s []string
	if p.IsDraft {
		s = append(s, "draft")
	}
	switch p.ChecksState {
	case "fail":
		s = append(s, "CI failing")
	case "pending":
		s = append(s, "CI running")
	}
	if p.ReviewDecision == "CHANGES_REQUESTED" {
		s = append(s, "changes requested")
	}
	if p.OpenThreads > 0 {
		s = append(s, fmt.Sprintf("%d open threads", p.OpenThreads))
	}
	switch p.MergeState {
	case "BEHIND":
		s = append(s, "behind main")
	case "DIRTY":
		s = append(s, "conflicts")
	}
	switch {
	case p.HasLabel(gh.NeedsHuman):
		s = append(s, "held for verification")
	case queued:
		s = append(s, "queued")
	case len(s) == 0:
		s = append(s, "ready")
	}
	return s
}

// agentGlyph marks a herdr agent state in herdr's own colours: working
// yellow, blocked red, done cyan, idle green, anything else grey. A tab with
// no agent gets none.
func agentGlyph(status string) glyph {
	switch status {
	case "":
		return glyph{}
	case "working":
		return glyph{"●", warnSt}
	case "blocked":
		return glyph{"▲", errSt}
	case "done":
		return glyph{"✔", doneSt}
	case "idle":
		return glyph{"○", okSt}
	}
	return glyph{"?", dim}
}

// prGlyph marks a PR's most pressing state, in prStates' terms.
func prGlyph(p gh.OpenPR, queued bool) glyph {
	switch {
	case p.IsDraft:
		return glyph{"◌", dim}
	case p.MergeState == "DIRTY", p.ChecksState == "fail":
		return glyph{"✘", errSt}
	case p.ReviewDecision == "CHANGES_REQUESTED", p.OpenThreads > 0:
		return glyph{"✎", errSt}
	case p.HasLabel(gh.NeedsHuman):
		return glyph{"⏸", warnSt}
	case queued:
		return glyph{"⇶", doneSt}
	case p.ChecksState == "pending":
		return glyph{"◐", warnSt}
	case p.MergeState == "BEHIND":
		return glyph{"↓", warnSt}
	}
	return glyph{"✔", okSt}
}

func carState(c nilsson.Car) string {
	var s string
	switch c.MergeState {
	case "BEHIND":
		return "behind main, waits its turn to be brought level"
	case "CLEAN", "HAS_HOOKS":
		s = "level with main, merging"
	case "BLOCKED", "UNSTABLE":
		s = "level with main"
	default:
		s = strings.ToLower(orDash(c.MergeState))
	}
	switch c.CI {
	case "running":
		s += ", CI running"
	case "failing":
		s += ", CI failing"
	case "passing":
		s += ", CI green"
	}
	return s
}

func orDash(s string) string {
	if s == "" {
		return "–"
	}
	return s
}
