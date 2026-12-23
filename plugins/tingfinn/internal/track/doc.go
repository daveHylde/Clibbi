// Package track implements tracker.Tracker for Track, a self-hosted issue
// tracker with queues and keys such as ABC-22, and keeps the personal token it
// takes. No error here carries the token.
package track

import (
	"errors"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// Board is where a repo's issues are on Track.
type Board struct{ Host, Queue string }

const trackerDoc = "docs/agents/issue-tracker.md"

var (
	boardLink = regexp.MustCompile(`https://([A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]+)?)/board/([A-Z]+)\b`)
	docPath   = regexp.MustCompile(`[A-Za-z0-9_./-]+\.md\b`)
)

// Find reads the tracker doc of the repo at root: the one its AGENTS.md or
// CLAUDE.md names, else docs/agents/issue-tracker.md. A link
// https://<host>/board/<QUEUE> in it puts the issues on Track; false means
// GitHub.
func Find(root string) (Board, bool, error) {
	for _, doc := range []string{namedDoc(root), trackerDoc} {
		if doc == "" {
			continue
		}
		b, err := os.ReadFile(filepath.Join(root, doc))
		if errors.Is(err, fs.ErrNotExist) {
			continue
		}
		if err != nil {
			return Board{}, false, err
		}
		m := boardLink.FindStringSubmatch(string(b))
		if m == nil {
			return Board{}, false, nil
		}
		return Board{Host: strings.ToLower(m[1]), Queue: m[2]}, true, nil
	}
	return Board{}, false, nil
}

// namedDoc is the tracker doc AGENTS.md or CLAUDE.md names: the first path
// under an "Issue tracker" heading, or one called issue-tracker anywhere.
func namedDoc(root string) string {
	for _, file := range []string{"AGENTS.md", "CLAUDE.md"} {
		b, err := os.ReadFile(filepath.Join(root, file))
		if err != nil {
			continue
		}
		under := false
		for line := range strings.Lines(string(b)) {
			if strings.HasPrefix(line, "#") {
				under = strings.Contains(strings.ToLower(line), "issue tracker")
			}
			for _, p := range docPath.FindAllString(line, -1) {
				if (under || strings.Contains(p, "issue-tracker")) && !strings.Contains(line, "://") {
					return p
				}
			}
		}
	}
	return ""
}

// Open is the tracker of the repo at root when its issues are on Track: onTrack
// is false, with no tracker, when they are on GitHub. transport nil is the
// default one.
func Open(root string, s Store, transport http.RoundTripper) (t tracker.Tracker, onTrack bool, err error) {
	b, onTrack, err := Find(root)
	if err != nil || !onTrack {
		return nil, onTrack, err
	}
	token, err := s.Load(b.Host)
	if err != nil {
		return nil, true, err
	}
	return New(b, token.Value, transport), true, nil
}
