package dash

import (
	"fmt"
	"strings"
	"time"

	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// The screen's own layout, apart from the snapshot's Markdown: a stats
// dashboard of cards at the top (slots, merge mode, merge train) and one line
// for each session off the board.

const (
	cardMin = 24 // narrowest card; fewer columns below this
	cardGap = 3
)

var cardGapSt = lipgloss.NewStyle().Faint(true)

// dashRows adds the dashboard: its cards in as many columns as the width holds,
// wrapping to further rows of cards on a narrow pane.
func (m *Model) dashRows(b *ovBuilder) {
	var cards [][]string
	if c := m.slotsCard(); c != nil {
		cards = append(cards, c)
	}
	if c := m.modeCard(); c != nil {
		cards = append(cards, c)
	}
	cards = append(cards, m.trainCard())
	b.rows = append(b.rows, ovRow{key: "dash", lines: layoutCards(cards, b.w)})
}

// layoutCards lays cards side by side, n to a row, each padded to its column.
func layoutCards(cards [][]string, w int) []string {
	n := clamp((w+cardGap)/(cardMin+cardGap), 1, len(cards))
	cw := (w - cardGap*(n-1)) / n
	var out []string
	for i := 0; i < len(cards); i += n {
		row := cards[i:min(i+n, len(cards))]
		h := 0
		for _, c := range row {
			h = max(h, len(c))
		}
		if i > 0 {
			out = append(out, "")
		}
		for y := 0; y < h; y++ {
			var parts []string
			for _, c := range row {
				l := ""
				if y < len(c) {
					l = ansi.Truncate(c[y], cw, "…")
				}
				parts = append(parts, l+strings.Repeat(" ", max(0, cw-ansi.StringWidth(l))))
			}
			out = append(out, strings.TrimRight(strings.Join(parts, cardGapSt.Render(" │ ")), " "))
		}
	}
	return out
}

// cardTitle is a card's first line: its name, then its headline state.
func cardTitle(name, state string) string {
	s := titleSt.Render(strings.ToUpper(name))
	if state != "" {
		s += "  " + state
	}
	return s
}

// bar is a progress bar of n cells, frac of them filled in st.
func bar(frac float64, n int, st lipgloss.Style) string {
	f := clamp(int(frac*float64(n)+0.5), 0, n)
	if frac > 0 && f == 0 {
		f = 1 // anything above nothing shows
	}
	return st.Render(strings.Repeat("█", f)) + dim.Render(strings.Repeat("░", n-f))
}

// modeCard shows the merge mode in its colour and what it means; nil without the board files.
func (m *Model) modeCard() []string {
	d := m.ov.doc
	if d == nil {
		return nil
	}
	mode := d.MergeMode.Mode
	var st lipgloss.Style
	var means string
	switch mode {
	case "all":
		st, means = okSt, "queues every ready PR"
	case "safe-only":
		st, means = warnSt, "queues low-risk only"
	case "none":
		st, means = errSt, "every PR comes to you"
	default:
		st = dim
	}
	lines := []string{cardTitle("merge mode", ""), st.Bold(true).Render("■ " + orDash(mode))}
	if means != "" {
		lines = append(lines, dim.Render(means))
	}
	if d.MergeMode.SetAt != "" {
		lines = append(lines, dim.Render("set "+d.MergeMode.SetAt))
	}
	return lines
}

// trainCard shows the merge train: running or not, its window as a bar, its
// queue and what it last merged and pulled.
func (m *Model) trainCard() []string {
	t := m.ov.train
	var lines []string
	switch {
	case m.ov.trainErr != "":
		lines = []string{cardTitle("merge train", errSt.Render("✘ error")), errSt.Render(m.ov.trainErr)}
	case t == nil:
		lines = []string{cardTitle("merge train", dim.Render("○ never run"))}
	case t.Running:
		lines = []string{cardTitle("merge train", okSt.Render("● running"))}
		if !t.StartedAt.IsZero() && !t.StopsAt.IsZero() {
			span := t.StopsAt.Sub(t.StartedAt)
			frac := float64(m.now().Sub(t.StartedAt)) / float64(max(span, time.Second))
			lines = append(lines, t.StartedAt.Local().Format("15:04")+" "+bar(frac, 7, doneSt)+" "+t.StopsAt.Local().Format("15:04"))
		} else if !t.StartedAt.IsZero() {
			lines = append(lines, dim.Render("since "+t.StartedAt.Local().Format("15:04")))
		}
	default:
		lines = []string{cardTitle("merge train", warnSt.Render("■ stopped"))}
	}
	if t != nil {
		q := fmt.Sprintf("%d queued", len(t.Queue))
		st := dim
		if len(t.Queue) > 0 {
			st = doneSt
		}
		if t.Next != 0 {
			q += fmt.Sprintf(" · next #%d", t.Next)
		}
		lines = append(lines, st.Render("⇶ "+q))
		if e := t.LastMerged; e != nil {
			lines = append(lines, okSt.Render("✔")+dim.Render(fmt.Sprintf(" merged #%d · %s", e.PR, relTime(e.At))))
		}
		if e := t.LastPulled; e != nil {
			s := fmt.Sprintf(" pulled #%d · %s", e.PR, relTime(e.At))
			if e.Reason != "" {
				s += ": " + e.Reason
			}
			lines = append(lines, errSt.Render("✘")+dim.Render(clean1(s)))
		}
		if !t.UpdatedAt.IsZero() {
			lines = append(lines, dim.Render("updated "+relTime(t.UpdatedAt)))
		}
	}
	why := "train not running"
	if t != nil && t.Running {
		why = "not in its queue"
	}
	for _, p := range m.ov.prs {
		if p.AutoMerge && !m.onTrain(p.Number) {
			lines = append(lines, warnSt.Render(fmt.Sprintf("⚠ #%d queued, %s", p.Number, why)))
		}
	}
	return lines
}

// tabLine adds a tab as one line: its mark, place and label, then the kid's
// title dimmed. The kid's state, PR and next step are the snapshot's.
func (b *ovBuilder) tabLine(r ovRow, g glyph, place string, k *nilsson.Kid) {
	r.sel = true
	avail := max(4, b.w-2)
	head := ansi.Truncate(clean1(place), avail, "…")
	line := head
	if desc := kidDesc(k); desc != "" && ansi.StringWidth(head)+4 < avail {
		line += dim.Render(ansi.Truncate(" · "+clean1(desc), avail-ansi.StringWidth(head), "…"))
	}
	mark := " "
	if g.mark != "" {
		mark = g.st.Render(g.mark)
	}
	r.lines = []string{mark + " " + line}
	b.rows = append(b.rows, r)
}

// kidDesc is a kid's short description: what it works on, without refs.
func kidDesc(k *nilsson.Kid) string {
	if k == nil {
		return ""
	}
	t := k.Title
	if t == "" && k.Issue != "" {
		t = refText(k.Issue)
	}
	if k.Role == "spec" {
		t = strings.TrimSpace("spec: " + t)
	}
	return t
}
