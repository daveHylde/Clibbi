package dash

import (
	"context"
	"fmt"
	"time"

	tea "github.com/charmbracelet/bubbletea"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// remindGap is the least time between two reminders, whatever they are about.
const remindGap = time.Minute

// Reminder re-pings the user about the waiting item in front of them (the
// first in the curated list) while it still waits: Every after it arose or was
// last pinged, never two pings within remindGap. One item at a time, so the
// user is never pinged once per item. Every <= 0 turns it off.
type Reminder struct {
	Every   time.Duration
	Now     func() time.Time
	last    map[string]time.Time // item key → when it arose or was last pinged
	lastAny time.Time
}

func waitKey(w nilsson.Waiting) string { return w.Machine + "\x00" + w.Tab + "\x00" + w.What }

// Due reports whether to ping about top now, and records the ping.
func (r *Reminder) Due(top nilsson.Waiting) bool {
	if r == nil || r.Every <= 0 {
		return false
	}
	now := time.Now()
	if r.Now != nil {
		now = r.Now()
	}
	if r.last == nil {
		r.last = map[string]time.Time{}
	}
	k := waitKey(top)
	since, seen := r.last[k]
	if !seen {
		// herr-nilsson pinged when the item reached the user; count from then.
		since = top.Since
		if since.IsZero() || since.After(now) {
			since = now
		}
		r.last[k] = since
	}
	if now.Sub(since) < r.Every || now.Sub(r.lastAny) < remindGap {
		return false
	}
	r.last[k], r.lastAny = now, now
	return true
}

// remindCmd pings the user about the first waiting item when it is due, with
// herr-nilsson's pane as the place to go: the user deals with herr-nilsson only.
func (m *Model) remindCmd() tea.Cmd {
	d := m.ov.doc
	if m.Remind == nil || d == nil || len(d.Waiting) == 0 || !m.Remind.Due(d.Waiting[0]) {
		return nil
	}
	h, agent, top, n := m.herdr, m.nilssonAgent(), d.Waiting[0], len(d.Waiting)
	title := fmt.Sprintf("%s: %d waiting on you", agent, n)
	body := clean1(fmt.Sprintf("Go to %s's pane: %s", agent, top.What))
	return func() tea.Msg {
		cx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		if err := h.Notify(cx, title, body); err != nil {
			return statusMsg{err: fmt.Errorf("reminder: %w", err)}
		}
		return statusMsg{text: "reminded you: " + clean1(top.What)}
	}
}
