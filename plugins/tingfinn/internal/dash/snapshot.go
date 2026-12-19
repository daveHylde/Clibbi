package dash

import (
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/ansi"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
)

// snapshotWidth is wide enough that no row is cut or wrapped.
const snapshotWidth = 1000

// Snapshot loads the board once, synchronously, and returns it as plain text:
// the same sections and rows the TUI shows, without colour or the frame.
func Snapshot(c *gh.Client, repo, path string, h nilsson.Herdr) string {
	m := New(c, repo, path)
	m.herdr = h
	m.ov.trainPath = nilsson.TrainPath(repo)
	m.ovFiles(true)
	runSync(m, m.ovLoad(true, true))
	lines := []string{"tingfinn · " + repo}
	if path != "" {
		lines[0] += " · " + m.nilssonAgent()
	}
	for _, r := range m.ovRows(snapshotWidth) {
		for _, l := range r.lines {
			lines = append(lines, strings.TrimRight(ansi.Strip(l), " "))
		}
	}
	return strings.Join(lines, "\n") + "\n"
}

// runSync runs cmd and everything it leads to on this goroutine, applying the
// loads' results to m.
func runSync(m *Model, cmd tea.Cmd) {
	if cmd == nil {
		return
	}
	switch msg := cmd().(type) {
	case tea.BatchMsg:
		for _, c := range msg {
			runSync(m, c)
		}
	case applyMsg:
		runSync(m, msg(m))
	}
}
