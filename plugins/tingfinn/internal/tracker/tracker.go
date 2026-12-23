// Package tracker is the interface to a repo's issues, apart from any one
// issue tracker: package gh implements it for GitHub.
package tracker

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Ref is an issue reference: a GitHub number ("143") or a Track key ("ABC-22").
type Ref string

var refForm = regexp.MustCompile(`^([1-9][0-9]*|[A-Z]+-[0-9]+)$`)

// ParseRef reads s as an issue reference.
func ParseRef(s string) (Ref, error) {
	if !refForm.MatchString(s) {
		return "", fmt.Errorf("%q is not an issue reference (a number, or a key like ABC-22)", s)
	}
	return Ref(s), nil
}

// Unreadable marks an issue field that names no reference: the item has no
// issue, and its text is not searched for one.
const Unreadable Ref = "?"

// UnmarshalJSON reads r from a number or a string, with or without a "#"; 0
// and "" are no issue, anything else Unreadable.
func (r *Ref) UnmarshalJSON(b []byte) error {
	s := strings.Trim(string(b), `"`)
	if s == "" || s == "0" || s == "null" {
		*r = ""
		return nil
	}
	ref, err := ParseRef(strings.TrimPrefix(s, "#"))
	if err != nil {
		ref = Unreadable
	}
	*r = ref
	return nil
}

// Number is r's GitHub issue number; false when r is a Track key.
func (r Ref) Number() (int, bool) {
	n, err := strconv.Atoi(string(r))
	return n, err == nil
}

// Status is where an issue stands.
type Status string

// The statuses, lowest to highest; WontDo ends an issue without doing it.
const (
	Backlog     Status = "backlog"
	Todo        Status = "todo"
	InProgress  Status = "in_progress"
	Review      Status = "review"
	ReadyDeploy Status = "ready_deploy"
	Done        Status = "done"
	WontDo      Status = "wont_do"
)

// Statuses are every Status, lowest to highest.
var Statuses = []Status{Backlog, Todo, InProgress, Review, ReadyDeploy, Done, WontDo}

// plain drops what a status or priority name may be written with or without.
var plain = strings.NewReplacer(" ", "", "_", "", "'", "", "’", "")

func norm(s string) string { return plain.Replace(strings.ToLower(s)) }

// ParseStatus reads a status by any of its names: case, spaces, underscores
// and apostrophes do not count, and "Ready to deploy" is ready_deploy.
func ParseStatus(s string) (Status, bool) {
	n := norm(s)
	if n == "readytodeploy" {
		return ReadyDeploy, true
	}
	i := slices.IndexFunc(Statuses, func(st Status) bool { return norm(string(st)) == n })
	if i < 0 {
		return "", false
	}
	return Statuses[i], true
}

// Priority is how much an issue matters; "" is none.
type Priority string

// Priorities are the priorities an issue can have, top first.
var Priorities = []Priority{"critical", "high", "medium", "low"}

// ParsePriority reads a priority by name, as ParseStatus does.
func ParsePriority(s string) (Priority, bool) {
	i := slices.IndexFunc(Priorities, func(p Priority) bool { return norm(string(p)) == norm(s) })
	if i < 0 {
		return "", false
	}
	return Priorities[i], true
}

// Issue is an issue as a tracker has it.
type Issue struct {
	Ref      Ref       `json:"ref"`
	Title    string    `json:"title"`
	URL      string    `json:"url"`
	Open     bool      `json:"open"`
	Status   Status    `json:"status"`
	Priority Priority  `json:"priority"`
	Labels   []string  `json:"labels"`
	Parent   Ref       `json:"parent"`   // "" for none
	Blockers []Ref     `json:"blockers"` // open ones; another repository's is "owner/repo#n", not a Ref ParseRef takes
	Updated  time.Time `json:"updated"`
	// Progress is List's, for the board: how many of the issue's sub-issues are
	// done or wont_do, whoever has them.
	Progress Progress `json:"-"`
	// Assignee is who has the issue, "" for nobody; Others is that it is
	// someone else than the user. Only Track fills them.
	Assignee string `json:"-"`
	Others   bool   `json:"-"`
}

// Progress is how much of an issue's sub-issues is finished.
type Progress struct{ Done, Total int }

// Tracker reads and changes a repo's issues. A read that works but is missing
// something says what in its warning.
type Tracker interface {
	Show(ctx context.Context, ref Ref) (issue Issue, warning string, err error)
	// List is the open issues, only those labelled label when it is not "".
	List(ctx context.Context, label string) (issues []Issue, warning string, err error)
	SetStatus(ctx context.Context, ref Ref, s Status) error
	SetPriority(ctx context.Context, ref Ref, p Priority) error
	AddLabel(ctx context.Context, ref Ref, label string) error
	RemoveLabel(ctx context.Context, ref Ref, label string) error
}

// ErrNoBoard is what a write returns when the tracker has nowhere to keep the
// value, or the token may not write it: it fails until the repo is set up.
var ErrNoBoard = errors.New("no board")

type noBoard struct{ error }

func (noBoard) Is(target error) bool { return target == ErrNoBoard }

// NoBoard marks err as ErrNoBoard, keeping its text.
func NoBoard(err error) error { return noBoard{err} }

// Advance sets ref's status to s only when that moves it forward: an issue as
// far or further, done or wont_do is left alone. It returns the status ref has
// afterwards and whether it changed.
func Advance(ctx context.Context, t Tracker, ref Ref, s Status) (Status, bool, error) {
	i, _, err := t.Show(ctx, ref)
	if err != nil {
		return "", false, err
	}
	rank := func(s Status) int { return slices.Index(Statuses, s) }
	if i.Status == Done || i.Status == WontDo || rank(i.Status) >= rank(s) {
		return i.Status, false, nil
	}
	if err := t.SetStatus(ctx, ref, s); err != nil {
		return "", false, err
	}
	return s, true, nil
}
