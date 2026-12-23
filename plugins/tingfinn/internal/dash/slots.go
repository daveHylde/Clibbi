package dash

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os/exec"
	"strconv"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

// SlotCount is one kind's count in the slot command's status.
type SlotCount struct {
	Used  json.RawMessage `json:"used"` // none = not counted yet, null = unreadable
	Total int             `json:"total"`
	Limit int             `json:"limit"` // the unfinished specs' total
}

func (c SlotCount) of() int { return max(c.Total, c.Limit) }

func (c SlotCount) String() string {
	used := string(c.Used)
	switch used {
	case "":
		used = "not counted"
	case "null":
		used = "unreadable"
	}
	return fmt.Sprintf("%s/%d", used, c.of())
}

// SlotStatus is what the slot command's `status --json` answers.
type SlotStatus struct {
	Spec            SlotCount `json:"spec"`
	Agent           SlotCount `json:"agent"`
	Heavy           SlotCount `json:"heavy"`
	UnfinishedSpecs SlotCount `json:"unfinishedSpecs"`
	Paused          *string   `json:"paused"` // why new work is paused; nil = it is not
}

type slotKind struct {
	name  string
	count SlotCount
}

func (s SlotStatus) kinds() []slotKind {
	return []slotKind{{"specs", s.Spec}, {"agents", s.Agent}, {"heavy", s.Heavy}, {"unfinished specs", s.UnfinishedSpecs}}
}

// Slots asks the slot command for its status; a failure is its last error line.
func Slots(ctx context.Context, command string) (s SlotStatus, err error) {
	var out, errOut bytes.Buffer
	cmd := exec.CommandContext(ctx, command, "status", "--json")
	cmd.Stdout, cmd.Stderr = &out, &errOut
	if err = cmd.Run(); err != nil {
		if said := strings.TrimSpace(errOut.String()); said != "" {
			err = errors.New(said[strings.LastIndexByte(said, '\n')+1:])
		}
		return s, err
	}
	err = json.Unmarshal(out.Bytes(), &s)
	return s, err
}

// slotsLoad refreshes the slots when --slots names the slot command.
func (m *Model) slotsLoad() tea.Cmd {
	if m.SlotCommand == "" || m.ov.busySlots {
		return nil
	}
	m.ov.busySlots = true
	run, command := m.slots, m.SlotCommand
	return func() tea.Msg {
		cx, cancel := ctx()
		defer cancel()
		s, err := run(cx, command)
		return applyMsg(func(m *Model) tea.Cmd {
			m.ov.busySlots = false
			m.ov.slotStatus, m.ov.slotErr = &s, ""
			if err != nil {
				m.ov.slotStatus, m.ov.slotErr = nil, oneLine("slots: "+err.Error())
			}
			m.ovRebuild()
			return nil
		})
	}
}

// slotsRows puts the slots line at the top of the snapshot; the screen shows the
// slots card instead.
func (m *Model) slotsRows(b *ovBuilder) {
	s := m.ov.slotStatus
	switch {
	case m.SlotCommand == "":
	case m.ov.slotErr != "":
		b.line("slots", m.ov.slotErr, errSt)
	case s == nil:
		b.line("slots", "slots: checking…", dim)
	default:
		var parts []string
		for _, k := range s.kinds() {
			parts = append(parts, k.name+" "+k.count.String())
		}
		st := dim
		if s.Paused != nil {
			parts, st = append(parts, "paused: "+*s.Paused), warnSt
		}
		b.line("slots", "slots: "+strings.Join(parts, " · "), st)
	}
}

// slotsCard shows each kind of slot, and why new work is paused; nil without --slots.
func (m *Model) slotsCard() []string {
	s := m.ov.slotStatus
	switch {
	case m.SlotCommand == "":
		return nil
	case m.ov.slotErr != "":
		return append([]string{cardTitle("slots", errSt.Render("✘ error"))}, wrapLines(m.ov.slotErr, cardMin, "", "", errSt)...)
	case s == nil:
		return []string{cardTitle("slots", dim.Render("checking…"))}
	}
	head := ""
	if s.Paused != nil {
		head = warnSt.Render("▲ paused")
	}
	lines := []string{cardTitle("slots", head)}
	for _, k := range s.kinds() {
		// "unfinished specs" would not leave room for its bar.
		lines = append(lines, meter(strings.TrimSuffix(k.name, " specs"), k.count))
	}
	if s.Paused != nil && *s.Paused != "" {
		lines = append(lines, wrapLines("paused: "+*s.Paused, cardMin, "", "", warnSt)...)
	}
	return lines
}

// meter is a kind's label, then its bar and count, or the count alone when
// there is no number to draw.
func meter(label string, c SlotCount) string {
	label = fmt.Sprintf("%-11s", label)
	used, err := strconv.Atoi(string(c.Used))
	if err != nil {
		st := dim
		if string(c.Used) == "null" {
			st = errSt
		}
		return label + st.Render(c.String())
	}
	var st lipgloss.Style = okSt
	if used >= c.of() {
		st = warnSt
	}
	return label + bar(float64(used)/float64(max(1, c.of())), 7, st) + " " + st.Render(c.String())
}
