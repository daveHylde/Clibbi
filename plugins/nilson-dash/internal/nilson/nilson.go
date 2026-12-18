// Package nilson reads what the dashboard shows besides GitHub: hr-nilson's
// JSON (its judgement), a merge train's status.json and herdr's tabs and agents.
package nilson

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// Version is the nilson JSON schema version this build reads.
const Version = 1

// Doc is hr-nilson's JSON: only what nilson alone knows. Everything else on the
// dashboard (tabs, PRs, train, triage) is read live. Schema: README.md.
type Doc struct {
	Version   int       `json:"version"`
	Repo      string    `json:"repo"`
	UpdatedAt time.Time `json:"updated_at"`
	EndGoal   string    `json:"end_goal"`
	MergeMode struct {
		Mode  string `json:"mode"`
		SetAt string `json:"set_at"`
	} `json:"merge_mode"`
	Waiting []Waiting `json:"waiting"`
	Kids    []Kid     `json:"kids"`
	Plan    []Plan    `json:"plan"`
}

// Waiting is one item waiting on the user, with the tab where it is acted on.
type Waiting struct {
	Machine  string    `json:"machine,omitempty"` // herdr machine label; "" = this machine
	Tab      string    `json:"tab"`               // tab label, without herdr's "[N] " prefix
	What     string    `json:"what"`
	Unblocks string    `json:"unblocks"`
	Since    time.Time `json:"since"`
}

// Kid is one agent session working in the repo.
type Kid struct {
	Name    string `json:"name"`              // herdr agent name
	Machine string `json:"machine,omitempty"` // "" = this machine
	Issue   int    `json:"issue,omitempty"`
	Title   string `json:"title,omitempty"`
	State   string `json:"state"` // working, draft, ready, queued, blocked, …
	PR      int    `json:"pr,omitempty"`
	Asks    string `json:"asks,omitempty"`
	Next    string `json:"next,omitempty"`
}

// Plan is work not yet started, in run order.
type Plan struct {
	Item         string   `json:"item"`
	ParallelWith []string `json:"parallel_with,omitempty"`
}

// LoadDoc reads and checks a nilson JSON file.
func LoadDoc(path string) (Doc, error) {
	var d Doc
	b, err := os.ReadFile(path)
	if err != nil {
		return d, err
	}
	if err := json.Unmarshal(b, &d); err != nil {
		return d, fmt.Errorf("%s: %w", filepath.Base(path), err)
	}
	if d.Version != Version {
		return d, fmt.Errorf("%s: schema version %d, nilson-dash reads %d", filepath.Base(path), d.Version, Version)
	}
	return d, nil
}

// TrainVersion is the status.json schema version this build reads.
const TrainVersion = 1

// Train is a merge train's status.json, written by merge-train.sh each round.
type Train struct {
	Version    int       `json:"version"`
	Repo       string    `json:"repo"`
	UpdatedAt  time.Time `json:"updated_at"`
	Running    bool      `json:"running"`
	PID        int       `json:"pid"`
	StartedAt  time.Time `json:"started_at"`
	StopsAt    time.Time `json:"stops_at"`
	Queue      []Car     `json:"queue"`
	Next       int       `json:"next"`
	LastMerged *Event    `json:"last_merged"`
	LastPulled *Event    `json:"last_pulled"`
}

// Car is one PR on the train, in landing order.
type Car struct {
	PR         int    `json:"pr"`
	Title      string `json:"title"`
	MergeState string `json:"merge_state"` // BEHIND, BLOCKED, CLEAN, UNSTABLE, …
	CI         string `json:"ci"`          // running, passing, failing or "" (not checked: behind)
	Notify     string `json:"notify,omitempty"`
}

// Event is the last PR merged or pulled.
type Event struct {
	PR     int       `json:"pr"`
	At     time.Time `json:"at"`
	Reason string    `json:"reason,omitempty"`
}

// TrainDir is repo's ("owner/name") merge train state dir.
func TrainDir(repo string) string {
	base := os.Getenv("XDG_STATE_HOME")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, ".local", "state")
	}
	return filepath.Join(base, "merge-train", strings.ReplaceAll(repo, "/", "_"))
}

// TrainPath is repo's status.json.
func TrainPath(repo string) string { return filepath.Join(TrainDir(repo), "status.json") }

// LoadTrain reads a status.json; ok is false when there is none. The train
// runs while its lock (the lock file beside status.json) is held; without a
// lock file, while its pid is alive. Whatever the file says otherwise.
func LoadTrain(path string) (t Train, ok bool, err error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return t, false, nil
	}
	if err != nil {
		return t, false, err
	}
	if err := json.Unmarshal(b, &t); err != nil {
		return t, false, fmt.Errorf("train status.json: %w", err)
	}
	if t.Version != TrainVersion {
		return t, false, fmt.Errorf("train status.json: schema version %d, nilson-dash reads %d", t.Version, TrainVersion)
	}
	if held, known := lockHeld(filepath.Join(filepath.Dir(path), "lock")); known {
		t.Running = held
	} else if t.Running && !alive(t.PID) {
		t.Running = false
	}
	return t, true, nil
}

// lockHeld reports whether a process holds an flock on path, read from
// /proc/locks so the probe never takes the lock itself (a probe that took it
// could make the train's own flock -n fail). known is false when it cannot
// tell: no lock file, or no /proc/locks (not Linux).
func lockHeld(path string) (held, known bool) {
	var st syscall.Stat_t
	if err := syscall.Stat(path, &st); err != nil {
		return false, false
	}
	locks, err := os.ReadFile("/proc/locks")
	if err != nil {
		return false, false
	}
	dev := uint64(st.Dev)
	major := (dev>>8)&0xfff | (dev>>32)&^0xfff
	minor := dev&0xff | (dev>>12)&^0xff
	id := fmt.Sprintf("%02x:%02x:%d", major, minor, st.Ino)
	for _, line := range strings.Split(string(locks), "\n") {
		f := strings.Fields(line)
		// "1: FLOCK ADVISORY WRITE <pid> <maj:min:ino> 0 EOF"; blocked waiters carry "->".
		if len(f) >= 6 && f[1] == "FLOCK" && f[5] == id {
			return true, true
		}
	}
	return false, true
}

// alive reports whether process pid exists (EPERM: exists, not ours).
func alive(pid int) bool {
	if pid <= 0 {
		return false
	}
	err := syscall.Kill(pid, 0)
	return err == nil || errors.Is(err, syscall.EPERM)
}

// Stamp is a file's change stamp; "" when it does not exist.
func Stamp(path string) string {
	fi, err := os.Stat(path)
	if err != nil {
		return ""
	}
	return fmt.Sprintf("%d %d", fi.ModTime().UnixNano(), fi.Size())
}
