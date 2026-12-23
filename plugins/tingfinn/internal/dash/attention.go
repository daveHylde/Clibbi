package dash

import (
	"slices"
	"strings"

	tea "github.com/charmbracelet/bubbletea"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// attentionLoad refreshes who waits when --attention names the script. A
// failed run lists nobody, so the board shows what it did without it.
func (m *Model) attentionLoad() tea.Cmd {
	script := m.AttentionScript
	if script == "" || m.ov.busyAttn {
		return nil
	}
	m.ov.busyAttn = true
	return func() tea.Msg {
		cx, cancel := ctx()
		defer cancel()
		sessions, err := nilsson.Attention(cx, script)
		return applyMsg(func(m *Model) tea.Cmd {
			m.ov.busyAttn = false
			m.ov.waiters, m.ov.attnErr = sessions, ""
			if err != nil {
				m.ov.attnErr = clean1(oneLine("attention failed: " + err.Error()))
			}
			m.ovRebuild()
			return nil
		})
	}
}

// detected is a waiting session with its tab in the repo's workspace.
type detected struct {
	nilsson.Session
	tab nilsson.Tab
}

// detectedWaiting is the sessions attention lists in the repo's workspace that
// no listed item stands for (covered holds the items' tab ids), the longest
// wait first. herr-nilsson ending its turn on the queue, or asking about its
// top item on a card, is the listed items' wait: no row, and its tab is added
// to covered. A permission dialog of its is not.
func (m *Model) detectedWaiting(listed int, covered map[string]bool) []detected {
	var out []detected
	explained := ""
	for _, s := range m.ov.waiters {
		if covered[s.Tab] {
			continue
		}
		if listed > 0 && (s.Kind == "queue" || s.Kind == "question" && strings.EqualFold(s.Name, m.nilssonAgent())) {
			explained = s.Tab
			continue
		}
		for _, t := range m.ov.tabs[""] {
			if t.ID == s.Tab {
				out = append(out, detected{s, t})
				break
			}
		}
	}
	if explained != "" {
		covered[explained] = true
	}
	slices.SortStableFunc(out, func(a, b detected) int { return int(a.Since - b.Since) })
	return out
}

// place is the session's tab, then its agent name when the tab is not called it.
func (d detected) place() string {
	s := tabPlace(d.tab)
	// A name with " / " is attention's stand-in for a session without one.
	if !strings.EqualFold(d.Name, d.tab.Label) && !strings.Contains(d.Name, " / ") {
		s += " · " + d.Name
	}
	return s
}
