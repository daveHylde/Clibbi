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
	// List is tracker.Tracker's, with each issue's Parent, Blockers and
	// Progress filled as far as the tracker has them.
	List(ctx context.Context, label string) (issues []tracker.Issue, warning string, err error)
	// Closed is the issues closed since then, each done or wont_do.
	Closed(ctx context.Context, since time.Time) ([]tracker.Issue, error)
}

var _ Source = (*gh.Client)(nil)

// keyed is a Source whose issues are keys of one queue, as on Track.
type keyed interface{ Queue() string }

// noticed is a Source with something to say above the board that takes no
// column from it, as Track's about a token about to expire.
type noticed interface{ Notice() string }

// SetSource puts the board's issues somewhere else than GitHub; the PRs still
// come from there.
func (m *Model) SetSource(s Source) { m.src = s }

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
	own  bool     // one of prs is not also its parent's
	next int      // its place on the plan, from 1; 0 when not on it
	wait []string // what its upcoming items wait for
}

// namedIn finds the queue's keys in a PR's branch and title; nil when the
// issues are GitHub numbers.
func (m *Model) namedIn() func(gh.OpenPR) []tracker.Ref {
	k, ok := m.src.(keyed)
	if !ok {
		return func(gh.OpenPR) []tracker.Ref { return nil }
	}
	key := regexp.MustCompile(`(?i)\b` + regexp.QuoteMeta(k.Queue()) + `-[0-9]+\b`)
	return func(p gh.OpenPR) (refs []tracker.Ref) {
		for _, found := range key.FindAllString(p.HeadRefName+" "+p.Title, -1) {
			refs = append(refs, tracker.Ref(strings.ToUpper(found)))
		}
		return refs
	}
}

// join ties the sessions and open PRs to the listed issues. A session is an
// issue's by the board files; a PR by its session, its closing references or
// its spec/<n>-… branch, and on Track, with no session, by a key in its branch
// or title.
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
		if e := at[k.Issue]; e != nil {
			e.kids = append(e.kids, k)
		}
	}
	named := m.namedIn()
	for _, p := range m.ov.prs {
		var refs []tracker.Ref
		for _, k := range kids {
			if k.Issue != "" && (k.PR == p.Number || k.Name != "" && k.Name == owners[p.Number]) {
				refs = append(refs, k.Issue)
			}
		}
		if len(refs) == 0 {
			refs = named(p)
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
				e.own = e.own || !slices.Contains(refs, e.is.Parent)
			}
		}
	}
	if d := m.ov.doc; d != nil {
		for i, p := range d.Plan {
			if e := at[p.Ref()]; e != nil && e.next == 0 {
				e.next = i + 1
			}
		}
		for _, u := range d.Upcoming {
			if e := at[u.Ref()]; e != nil && u.WaitsFor != "" {
				e.wait = append(e.wait, u.WaitsFor)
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
	depth              int // how far under its parent
	ref, title, status string
	sess, pr, note     string // note: its place on the plan and what it waits for
	progress           tracker.Progress
	sessSt, prSt       lipgloss.Style
	notes              []string // the snapshot's
}

// line is e as a row: the session with a live tab, and the PR that most wants
// attention, a dangling one first, then the session's.
func (m *Model) line(e *entry) boardLine {
	ref := e.is.Ref
	l := boardLine{ref: refText(ref), title: clean1(e.is.Title),
		r: ovRow{sel: true, key: "issue:" + string(ref), issue: ref, url: e.is.URL}, progress: e.is.Progress}
	var notes []string
	if e.next > 0 {
		notes = append(notes, fmt.Sprintf("next %d", e.next))
	}
	wait := e.wait
	if len(wait) == 0 {
		var on []string
		for _, b := range e.is.Blockers {
			on = append(on, refText(b))
		}
		if len(on) > 0 {
			wait = []string{strings.Join(on, ", ")}
		}
	}
	if len(wait) > 0 {
		notes = append(notes, "waits for "+strings.Join(wait, ", "))
	}
	l.note = clean1(strings.Join(notes, " · "))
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

// placed is an issue with how far under its parent its row is.
type placed struct {
	e     *entry
	depth int
}

// rowed are the issues that have a row: every one that is no sub-issue or waits
// for triage, and a sub-issue only while it has a session, a PR of its own or a
// waiting item. Someone else's issue has a row only while it has a session, a
// PR or a waiting item, unless it waits for triage.
func (m *Model) rowed(at map[tracker.Ref]*entry) map[tracker.Ref]bool {
	waiting := map[tracker.Ref]bool{}
	if d := m.ov.doc; d != nil {
		for _, w := range d.Waiting {
			waiting[w.Ref()] = true
		}
	}
	out := map[tracker.Ref]bool{}
	for ref, e := range at {
		here := len(e.kids) > 0 || waiting[ref]
		switch {
		case ended(e.is): // counted, not listed
		case triaged(e.is):
			out[ref] = true
		case e.is.Others:
			out[ref] = here || len(e.prs) > 0
		default:
			out[ref] = e.is.Parent == "" || here || e.own
		}
	}
	return out
}

// ended reports whether the project calls is finished, open or not.
func ended(is tracker.Issue) bool {
	return is.Status == tracker.Done || is.Status == tracker.WontDo
}

func triaged(is tracker.Issue) bool {
	return slices.ContainsFunc(is.Labels, func(l string) bool { return strings.EqualFold(l, needsTriage) })
}

// before is a group's order: the furthest status first, then plan order, then
// the last updated.
func before(a, b *entry) bool {
	if a.is.Status != b.is.Status {
		return slices.Index(tracker.Statuses, a.is.Status) > slices.Index(tracker.Statuses, b.is.Status)
	}
	if a.next != b.next {
		return b.next == 0 || a.next != 0 && a.next < b.next
	}
	return a.is.Updated.After(b.is.Updated)
}

// groups are the board's headings with their issues: one for each priority that
// has any, then the needs-triage issues, which are in no priority's group. A
// sub-issue goes under its parent's row, else in its own group.
func (m *Model) groups(at map[tracker.Ref]*entry) (heads []string, in [][]placed) {
	has := m.rowed(at)
	byHead := map[tracker.Priority][]*entry{}
	under := map[tracker.Ref][]*entry{}
	var triage []*entry
	for _, is := range m.ov.issues {
		switch {
		case !has[is.Ref]:
		case triaged(is):
			triage = append(triage, at[is.Ref])
		case has[is.Parent]:
			under[is.Parent] = append(under[is.Parent], at[is.Ref])
		default:
			byHead[is.Priority] = append(byHead[is.Priority], at[is.Ref])
		}
	}
	var nest func(out []placed, es []*entry, depth int) []placed
	nest = func(out []placed, es []*entry, depth int) []placed {
		sort.SliceStable(es, func(i, j int) bool { return before(es[i], es[j]) })
		for _, e := range es {
			out = nest(append(out, placed{e, depth}), under[e.is.Ref], depth+1)
		}
		return out
	}
	add := func(name string, es []*entry, count bool) {
		if len(es) == 0 {
			return
		}
		rows := nest(nil, es, 0)
		if count {
			name = fmt.Sprintf("%s · %d", name, len(rows))
		}
		heads, in = append(heads, name), append(in, rows)
	}
	for _, p := range append(slices.Clone(tracker.Priorities), "") {
		name := strings.ToUpper(string(p))
		if p == "" {
			name = "NO PRIORITY"
		}
		add(name, byHead[p], true)
	}
	add("Needs triage · herr-nilsson puts these to you", triage, false)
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
		for _, p := range es {
			e := p.e
			l := m.line(e)
			l.group, l.depth = heads[i], p.depth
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
		count := func(is tracker.Issue) {
			if is.Status == tracker.WontDo {
				wontDo++
			} else {
				done++
			}
		}
		for _, c := range m.ov.closed {
			count(c)
		}
		since := m.now().Add(-closedWindow)
		for _, is := range m.ov.issues {
			if ended(is) && is.Updated.After(since) {
				count(is)
			}
		}
		b.line("closed", fmt.Sprintf("Done %d · won't do %d (last 30 days)", done, wontDo), dim)
	}
	onBoard := map[tracker.Ref]bool{}
	for _, l := range lines {
		onBoard[l.r.issue] = true
	}
	m.offRows(b, shown, kidShown, onBoard, snap)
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
	if m.ov.notice != "" {
		b.line("board-notice", m.ov.notice, warnSt)
	}
}

// boardColumns are the widths of the issue, status, progress, session and PR
// columns; dots is whether progress has room for them.
type boardColumns struct {
	issue, status, progress, sess, pr, avail int
	dots                                     bool
}

const (
	minTitle = 12 // the issue column is cut to this before the dots go
	maxNote  = 24 // what titles make room for of the last column
)

// progressText is p as dots and a count, or the count alone.
func progressText(p tracker.Progress, dots bool) string {
	if p.Total == 0 {
		return ""
	}
	count := fmt.Sprintf("%d/%d", p.Done, p.Total)
	if !dots {
		return count
	}
	return strings.Repeat("●", p.Done) + strings.Repeat("○", p.Total-p.Done) + " " + count
}

// leftCell is what goes before l's title: its indent and reference.
func (l boardLine) leftCell() string { return strings.Repeat("  ", l.depth) + l.ref }

func columns(lines []boardLine, w int) boardColumns {
	c := boardColumns{avail: max(4, w-1), dots: true}
	var note int
	for _, l := range lines {
		c.issue = max(c.issue, ansi.StringWidth(l.leftCell()+" "+l.title)+1)
		c.status = max(c.status, ansi.StringWidth(l.status))
		c.sess = max(c.sess, ansi.StringWidth(l.sess))
		c.pr = max(c.pr, ansi.StringWidth(l.pr))
		note = max(note, ansi.StringWidth(l.note))
	}
	c.sess = min(c.sess, maxSession)
	note = min(note, maxNote)
	fixed := func() int {
		c.progress = 0
		for _, l := range lines {
			c.progress = max(c.progress, ansi.StringWidth(progressText(l.progress, c.dots)))
		}
		if c.dots && c.progress > 0 {
			c.progress = max(c.progress, len("progress"))
		}
		n := 0
		for _, x := range []int{c.status, c.progress, c.sess, c.pr, note} {
			if x > 0 {
				n += x + 2
			}
		}
		return n
	}
	f := fixed()
	if f+min(c.issue, minTitle) > c.avail {
		c.dots = false
		f = fixed()
	}
	c.issue = min(c.issue, maxTitle, max(minTitle, c.avail-f))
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
		indent := strings.Repeat("  ", l.depth)
		if snap {
			text := l.ref + " " + l.title
			for _, part := range []string{l.status, progressText(l.progress, true), l.note} {
				if part != "" {
					text += " · " + part
				}
			}
			b.item(l.r, text, l.notes...)
			row := b.rows[len(b.rows)-1]
			for i := range row.lines {
				row.lines[i] = indent + row.lines[i]
			}
			continue
		}
		title := ansi.Truncate(l.title, max(1, c.issue-ansi.StringWidth(l.leftCell())-2), "…")
		s := " " + indent + titleSt.Render(l.ref) + " " + bold.Render(title) +
			strings.Repeat(" ", max(0, c.issue-ansi.StringWidth(" "+l.leftCell()+" "+title)))
		for _, x := range []struct {
			text string
			w    int
			st   lipgloss.Style
		}{{l.status, c.status, plain}, {progressText(l.progress, c.dots), c.progress, plain},
			{l.sess, c.sess, l.sessSt}, {l.pr, c.pr, l.prSt}} {
			if x.w > 0 {
				s += "  " + cell(x.text, x.w, x.st)
			}
		}
		if l.note != "" {
			s += "  " + dim.Render(l.note)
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
	}{{"status", c.status}, {"progress", c.progress}, {"session", c.sess}, {"PR", c.pr}} {
		if x.w > 0 {
			if x.name == "progress" && !c.dots {
				x.name = "" // no room beside the count alone
			}
			s += "  " + cell(x.name, x.w, dim)
		}
	}
	h.lines[0] = ansi.Truncate(strings.TrimRight(s, " "), c.avail, "…")
}

// offItems lists the plan and upcoming items of no issue shown.
func (m *Model) offItems(b *ovBuilder, onBoard map[tracker.Ref]bool) {
	d := m.ov.doc
	if d == nil || m.ov.issues == nil {
		return
	}
	for i, p := range d.Plan {
		if !onBoard[p.Ref()] {
			b.oneLine(ovRow{key: fmt.Sprintf("off-plan:%d", i)}, glyph{}, fmt.Sprintf("next %d · %s", i+1, p.Item))
		}
	}
	for i, u := range d.Upcoming {
		if !onBoard[u.Ref()] {
			s := u.What
			if u.WaitsFor != "" {
				s += " · waits for " + u.WaitsFor
			}
			b.oneLine(ovRow{key: fmt.Sprintf("off-upcoming:%d", i)}, glyph{}, s)
		}
	}
}

// offRows lists the sessions and open PRs tied to no issue shown: each tab that
// runs an agent (the snapshot: every tab), each session with no tab, then the
// PRs, a dangling one marked.
func (m *Model) offRows(b *ovBuilder, shownPR map[int]bool, shownKid map[string]bool, onBoard map[tracker.Ref]bool, snap bool) {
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
	m.offItems(sub, onBoard)
	if len(sub.rows) > 0 {
		b.head("Off board")
		b.rows = append(b.rows, sub.rows...)
	}
}
