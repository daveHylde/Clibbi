package dash

import (
	"context"
	"fmt"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// Source is the tracker the board reads its issues from.
type Source interface {
	// List is tracker.Tracker's.
	List(ctx context.Context, label string) (issues []tracker.Issue, warning string, err error)
	// Closed is the issues closed since then, each done or wont_do.
	Closed(ctx context.Context, since time.Time) ([]tracker.Issue, error)
}

var _ Source = (*gh.Client)(nil)

const (
	// closedWindow is how far back the done and won't do counts go.
	closedWindow = 30 * 24 * time.Hour
	needsTriage  = "needs-triage"
	maxTitle     = 46 // widest issue column
	maxSession   = 32 // widest session column
)

var statusNames = map[tracker.Status]string{
	tracker.Backlog: "backlog", tracker.Todo: "todo", tracker.InProgress: "in progress",
	tracker.Review: "review", tracker.ReadyDeploy: "ready to deploy",
}

var specBranch = regexp.MustCompile(`^spec/([1-9][0-9]*)-`)

// refText is ref as it is written: a GitHub number with its #, a Track key bare.
func refText(ref tracker.Ref) string {
	if _, ok := ref.Number(); ok {
		return "#" + string(ref)
	}
	return string(ref)
}

func numRef(n int) tracker.Ref { return tracker.Ref(fmt.Sprint(n)) }

// entry is one issue of the board with the sessions and open PRs that are its.
type entry struct {
	is   tracker.Issue
	kids []nilsson.Kid
	prs  []gh.OpenPR
}

// join ties the sessions and open PRs to the listed issues. A session is an
// issue's by the board files; a PR by its session, its closing references or
// its spec/<n>-… branch.
func (m *Model) join() map[tracker.Ref]*entry {
	at := map[tracker.Ref]*entry{}
	for _, is := range m.ov.issues {
		at[is.Ref] = &entry{is: is}
	}
	var kids []nilsson.Kid
	var owners map[int]string
	if d := m.ov.doc; d != nil {
		kids, owners = d.Kids, d.Owners
	}
	for _, k := range kids {
		if e := at[numRef(k.Issue)]; e != nil {
			e.kids = append(e.kids, k)
		}
	}
	for _, p := range m.ov.prs {
		var refs []tracker.Ref
		for _, k := range kids {
			if k.Issue != 0 && (k.PR == p.Number || k.Name != "" && k.Name == owners[p.Number]) {
				refs = append(refs, numRef(k.Issue))
			}
		}
		for _, n := range p.Closes {
			refs = append(refs, numRef(n))
		}
		if g := specBranch.FindStringSubmatch(p.HeadRefName); g != nil {
			refs = append(refs, tracker.Ref(g[1]))
		}
		for i, r := range refs {
			if e := at[r]; e != nil && !slices.Contains(refs[:i], r) {
				e.prs = append(e.prs, p)
			}
		}
	}
	return at
}

// prView is how PR p shows: whether it is queued, its mark, and its states
// ending in its owner; dangling when the board files name nobody for it.
func (m *Model) prView(p gh.OpenPR) (queued bool, g glyph, states []string, dangling bool) {
	queued = p.AutoMerge || m.onTrain(p.Number)
	g, states = prGlyph(p, queued), prStates(p, queued)
	owner := m.prOwner(p.Number, queued, p.HasLabel(gh.NeedsHuman))
	switch {
	case m.ov.doc == nil:
	case owner == "":
		return queued, glyph{"!", errSt}, append([]string{"dangling: no owner"}, states...), true
	default:
		states = append(states, "owner "+owner)
	}
	return queued, g, states, false
}

func (m *Model) prText(p gh.OpenPR, states []string) string {
	return fmt.Sprintf("#%d %s (%s) · %s", p.Number, p.Title, p.Author, strings.Join(states, ", "))
}

// kidTab is the tab kid k runs in; nil when none is live.
func (m *Model) kidTab(k nilsson.Kid) *nilsson.Tab {
	if k.Tab != "" {
		if t := m.findTab(k.Machine, k.Tab); t != nil {
			return t
		}
	}
	return m.findTab(k.Machine, k.Name)
}

func tabPlace(t nilsson.Tab) string {
	s := fmt.Sprintf("[%d] %s", t.Pos, t.Label)
	if t.Machine != "" {
		s = t.Machine + " " + s
	}
	return s
}

// boardLine is one issue's row before it is laid out in columns.
type boardLine struct {
	r                  ovRow
	group              string
	ref, title, status string
	sess, pr           string
	sessSt, prSt       lipgloss.Style
	notes              []string // the snapshot's
}

// line is e as a row: the session with a live tab, and the PR that most wants
// attention, a dangling one first, then the session's.
func (m *Model) line(e *entry) boardLine {
	ref := e.is.Ref
	l := boardLine{ref: refText(ref), title: clean1(e.is.Title),
		r: ovRow{sel: true, key: "issue:" + string(ref), issue: ref}}
	if m.ov.warning == "" {
		l.status = statusNames[e.is.Status]
	}

	var kid *nilsson.Kid
	var tab *nilsson.Tab
	for i := range e.kids {
		k := e.kids[i]
		t := m.kidTab(k)
		if kid == nil || tab == nil && t != nil {
			kid, tab = &e.kids[i], t
		}
		place := "no tab"
		if t != nil {
			place = strings.TrimSpace(tabPlace(*t) + " " + t.Status)
		}
		l.notes = append(l.notes, strings.Join([]string{"session " + k.Name, place, kidLine(k)}, " · "))
		if n := kidNote(k); n != "" {
			l.notes = append(l.notes, n)
		}
	}
	if kid != nil {
		l.r.agent, l.r.machine, l.r.tab = kid.Name, kid.Machine, tab
		l.sess, l.sessSt = "? no tab", dim
		if tab != nil {
			g := agentGlyph(tab.Status)
			state := tab.Status
			switch {
			case kid.State == "done" || kid.State == "gone":
				state = "finished"
			case len(tab.Agents) == 0:
				state = "agent gone"
			}
			place := fmt.Sprintf("[%d]", tab.Pos)
			if kid.Machine != "" {
				place = kid.Machine + " " + place
			}
			l.sess, l.sessSt = strings.TrimSpace(g.mark+" "+state+" "+place), g.st
		}
		if n := len(e.kids) - 1; n > 0 {
			l.sess += fmt.Sprintf(" +%d", n)
		}
	}

	rank := func(p gh.OpenPR) int {
		if _, _, _, dangling := m.prView(p); dangling {
			return 0
		}
		if kid != nil && kid.PR == p.Number {
			return 1
		}
		return 2
	}
	var top *gh.OpenPR
	for i := range e.prs {
		p := e.prs[i]
		_, _, states, _ := m.prView(p)
		l.notes = append(l.notes, "PR "+m.prText(p, states))
		if top == nil || rank(p) < rank(*top) {
			top = &e.prs[i]
		}
	}
	if top != nil {
		queued, g, _, dangling := m.prView(*top)
		l.r.pr, l.r.queued = top.Number, queued
		l.pr, l.prSt = fmt.Sprintf("#%d %s", top.Number, g.mark), g.st
		if dangling {
			l.pr += " dangling"
		}
		if n := len(e.prs) - 1; n > 0 {
			l.pr += fmt.Sprintf(" +%d", n)
		}
	}
	return l
}

// groups are the board's headings with their issues: one for each priority that
// has any, then the needs-triage issues, which are in no priority's group.
func (m *Model) groups(at map[tracker.Ref]*entry) (heads []string, in [][]*entry) {
	byHead := map[tracker.Priority][]*entry{}
	var triage []*entry
	for _, is := range m.ov.issues {
		if slices.ContainsFunc(is.Labels, func(l string) bool { return strings.EqualFold(l, needsTriage) }) {
			triage = append(triage, at[is.Ref])
			continue
		}
		byHead[is.Priority] = append(byHead[is.Priority], at[is.Ref])
	}
	add := func(head string, es []*entry) {
		if len(es) == 0 {
			return
		}
		sort.SliceStable(es, func(i, j int) bool {
			a, b := es[i].is, es[j].is
			if a.Status != b.Status {
				return slices.Index(tracker.Statuses, a.Status) > slices.Index(tracker.Statuses, b.Status)
			}
			return a.Updated.After(b.Updated)
		})
		heads, in = append(heads, head), append(in, es)
	}
	for _, p := range append(slices.Clone(tracker.Priorities), "") {
		name := strings.ToUpper(string(p))
		if p == "" {
			name = "NO PRIORITY"
		}
		add(fmt.Sprintf("%s · %d", name, len(byHead[p])), byHead[p])
	}
	add("Needs triage · herr-nilsson puts these to you", triage)
	return heads, in
}

// boardRows adds the errors, the issues in their groups, the closed counts and
// what is off the board.
func (m *Model) boardRows(b *ovBuilder, snap bool) {
	m.errorRows(b)
	at := m.join()
	heads, in := m.groups(at)
	var lines []boardLine
	shown := map[int]bool{}
	kidShown := map[string]bool{}
	for i, es := range in {
		for _, e := range es {
			l := m.line(e)
			l.group = heads[i]
			lines = append(lines, l)
			for _, p := range e.prs {
				shown[p.Number] = true
			}
			for _, k := range e.kids {
				kidShown[k.Name] = true
			}
		}
	}
	// Needs triage goes last, under the counts.
	n := slices.IndexFunc(lines, func(l boardLine) bool { return strings.HasPrefix(l.group, "Needs triage") })
	if n < 0 {
		n = len(lines)
	}
	switch {
	case m.ov.issues == nil && m.ov.issueErr == "":
		b.line("board-wait", "loading issues…", dim)
	case m.ov.issues != nil && len(lines) == 0:
		b.line("board-none", "no open issues", dim)
	}
	layout := columns(lines, b.w)
	layout.add(b, lines[:n], snap)
	if m.ov.closed != nil {
		done, wontDo := 0, 0
		for _, c := range m.ov.closed {
			if c.Status == tracker.WontDo {
				wontDo++
			} else {
				done++
			}
		}
		b.line("closed", fmt.Sprintf("Done %d · won't do %d (last 30 days)", done, wontDo), dim)
	}
	m.offRows(b, shown, kidShown, snap)
	layout.add(b, lines[n:], snap)
}

// errorRows are what could not be read, each said once, and what was lacking.
func (m *Model) errorRows(b *ovBuilder) {
	if m.ov.issueErr != "" {
		b.line("issues-err", m.ov.issueErr, errSt)
	}
	if m.ov.prsErr != "" && m.ov.prsErr != m.ov.issueErr {
		b.line("prs-err", m.ov.prsErr, errSt)
	}
	errKeys := make([]string, 0, len(m.ov.herdrErr))
	for k := range m.ov.herdrErr {
		errKeys = append(errKeys, k)
	}
	sort.Strings(errKeys)
	for _, k := range errKeys {
		e := m.ov.herdrErr[k]
		if k != "" {
			e = k + ": " + e
		}
		b.line("herdr-err:"+k, e, errSt)
	}
	if m.ov.warning != "" {
		b.line("board-warning", m.ov.warning, warnSt)
	}
}

// boardColumns are the widths of the issue, status, session and PR columns.
type boardColumns struct{ issue, status, sess, pr, avail int }

func columns(lines []boardLine, w int) boardColumns {
	c := boardColumns{avail: max(4, w-1)}
	for _, l := range lines {
		c.issue = max(c.issue, ansi.StringWidth(l.ref+" "+l.title)+1)
		c.status = max(c.status, ansi.StringWidth(l.status))
		c.sess = max(c.sess, ansi.StringWidth(l.sess))
		c.pr = max(c.pr, ansi.StringWidth(l.pr))
	}
	c.sess = min(c.sess, maxSession)
	fixed := 0
	for _, x := range []int{c.status, c.sess, c.pr} {
		if x > 0 {
			fixed += x + 2
		}
	}
	c.issue = min(c.issue, maxTitle, max(12, c.avail-fixed))
	return c
}

// cell is s cut or padded to w columns, then styled.
func cell(s string, w int, st lipgloss.Style) string {
	s = ansi.Truncate(s, w, "…")
	return st.Render(s) + strings.Repeat(" ", max(0, w-ansi.StringWidth(s)))
}

// add puts lines under their group headings; the first names the columns. The
// screen keeps each issue to one row, the snapshot lists all it holds.
func (c boardColumns) add(b *ovBuilder, lines []boardLine, snap bool) {
	group := ""
	for _, l := range lines {
		if l.group != group {
			group = l.group
			b.head(group)
			if !snap && !slices.ContainsFunc(b.rows[:len(b.rows)-1], func(r ovRow) bool { return r.issue != "" }) {
				c.name(&b.rows[len(b.rows)-1])
			}
		}
		if snap {
			text := l.ref + " " + l.title
			if l.status != "" {
				text += " · " + l.status
			}
			b.item(l.r, text, l.notes...)
			continue
		}
		title := ansi.Truncate(l.title, max(1, c.issue-ansi.StringWidth(l.ref)-2), "…")
		s := " " + titleSt.Render(l.ref) + " " + bold.Render(title) +
			strings.Repeat(" ", max(0, c.issue-ansi.StringWidth(" "+l.ref+" "+title)))
		for _, x := range []struct {
			text string
			w    int
			st   lipgloss.Style
		}{{l.status, c.status, plain}, {l.sess, c.sess, l.sessSt}, {l.pr, c.pr, l.prSt}} {
			if x.w > 0 {
				s += "  " + cell(x.text, x.w, x.st)
			}
		}
		l.r.lines = []string{ansi.Truncate(strings.TrimRight(s, " "), c.avail, "…")}
		b.rows = append(b.rows, l.r)
	}
}

// name writes the column names after the heading on row h.
func (c boardColumns) name(h *ovRow) {
	s := h.lines[0] + strings.Repeat(" ", max(0, c.issue-ansi.StringWidth(h.lines[0])))
	for _, x := range []struct {
		name string
		w    int
	}{{"status", c.status}, {"session", c.sess}, {"PR", c.pr}} {
		if x.w > 0 {
			s += "  " + cell(x.name, x.w, dim)
		}
	}
	h.lines[0] = ansi.Truncate(strings.TrimRight(s, " "), c.avail, "…")
}

// offRows lists the sessions and open PRs tied to no issue shown: each tab that
// runs an agent (the snapshot: every tab), each session with no tab, then the
// PRs, a dangling one marked.
func (m *Model) offRows(b *ovBuilder, shownPR map[int]bool, shownKid map[string]bool, snap bool) {
	sub := &ovBuilder{w: b.w}
	kidByAgent := map[string]nilsson.Kid{}
	var kids []nilsson.Kid
	if d := m.ov.doc; d != nil {
		kids = d.Kids
	}
	for _, k := range kids {
		kidByAgent[strings.ToLower(k.Name)] = k
	}
	// The tabs a shown issue's row stands for.
	taken := map[string]bool{}
	for _, k := range kids {
		if t := m.kidTab(k); t != nil && shownKid[k.Name] {
			taken[k.Machine+"\x00"+t.ID] = true
		}
	}
	machines := []string{""}
	for mc := range m.ov.tabs {
		if mc != "" {
			machines = append(machines, mc)
		}
	}
	sort.Strings(machines[1:])
	seenKid := map[string]bool{}
	nTabs := 0
	for _, mc := range machines {
		for _, t := range m.ov.tabs[mc] {
			nTabs++
			t := t
			place := tabPlace(t)
			text := place
			if t.Status != "" {
				text += " · " + t.Status
			}
			r := ovRow{key: "tab:" + mc + ":" + t.ID, tab: &t, machine: mc}
			var note string
			var kid *nilsson.Kid
			for _, a := range t.Agents {
				r.agent = a
				if k, ok := kidByAgent[strings.ToLower(a)]; ok {
					seenKid[strings.ToLower(a)] = true
					text += " · " + kidLine(k)
					note = kidNote(k)
					kid = &k
				}
			}
			// A tab left open after its session finished or its agent exited.
			var stale string
			named, isNamed := kidByAgent[strings.ToLower(t.Label)]
			if kid != nil && (kid.State == "gone" || kid.State == "done") {
				stale = " · finished, close the tab"
			} else if isNamed && len(t.Agents) == 0 {
				stale = " · agent gone"
				seenKid[strings.ToLower(named.Name)] = true
			}
			if taken[mc+"\x00"+t.ID] || !snap && len(t.Agents) == 0 && stale == "" {
				continue
			}
			text, place = text+stale, place+stale
			if snap {
				sub.iconItem(r, agentGlyph(t.Status), text, note)
			} else {
				sub.tabLine(r, agentGlyph(t.Status), place, kid)
			}
		}
	}
	for _, k := range kids {
		if seenKid[strings.ToLower(k.Name)] || shownKid[k.Name] {
			continue
		}
		nTabs++
		text := k.Name + " (no tab"
		if k.Machine != "" {
			text += " on " + k.Machine
		}
		r := ovRow{key: "kid:" + k.Name, agent: k.Name, machine: k.Machine}
		if snap {
			sub.iconItem(r, agentGlyph("unknown"), text+") · "+kidLine(k), kidNote(k))
		} else {
			sub.tabLine(r, agentGlyph("unknown"), text+")", &k)
		}
	}
	if nTabs == 0 && len(m.ov.herdrErr) == 0 {
		sub.line("tabs-none", "no herdr workspace for this repo", dim)
	}
	switch {
	case m.ov.prs == nil && m.ov.prsErr == "":
		sub.line("prs-wait", "PRs loading…", dim)
	case m.ov.prs != nil && len(m.ov.prs) == 0:
		sub.line("prs-none", "no open PRs", dim)
	}
	for _, p := range m.ov.prs {
		if shownPR[p.Number] {
			continue
		}
		queued, g, states, _ := m.prView(p)
		sub.oneLine(ovRow{key: fmt.Sprintf("pr:%d", p.Number), pr: p.Number, queued: queued}, g, m.prText(p, states))
	}
	if len(sub.rows) > 0 {
		b.head("Off board")
		b.rows = append(b.rows, sub.rows...)
	}
}
