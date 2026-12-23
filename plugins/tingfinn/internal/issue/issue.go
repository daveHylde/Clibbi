// Package issue is `tingfinn issue`: one command to read and change the
// repo's issues, whichever tracker has them. It prints JSON.
package issue

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

const usage = `usage: tingfinn issue <command> [--repo owner/name] [--project <n>]

  show <ref>
  list [--label <label>]
  queue
  status <ref> <status> [--forward]
  add-missing [--since <time>]
  priority <ref> <priority|none>
  label <ref> --add <label> | --remove <label>`

// Open returns the repo's tracker; project is --project, 0 when not given.
type Open func(project int) (tracker.Tracker, error)

// Run runs `tingfinn issue args` and returns its exit code: JSON on stdout,
// errors on stderr. Exit 3 is a write that returned tracker.ErrNoBoard. Nothing is opened or called for arguments it rejects.
// --repo is for the caller, which reads it through Repo to open the tracker.
func Run(ctx context.Context, args []string, open Open, stdout, stderr io.Writer) int {
	do, project, err := parse(args)
	if err != nil {
		fmt.Fprintf(stderr, "tingfinn issue: %v\n%s\n", err, usage)
		return 2
	}
	t, err := open(project)
	var out any
	if err == nil {
		out, err = do(ctx, t)
	}
	if err == nil {
		err = json.NewEncoder(stdout).Encode(out)
	}
	if err != nil {
		fmt.Fprintln(stderr, "tingfinn issue:", err)
		if errors.Is(err, tracker.ErrNoBoard) {
			return 3
		}
		return 1
	}
	return 0
}

// Repo is the --repo among args, "" when not given.
func Repo(args []string) string {
	o, _, _ := flags(args)
	return o.repo
}

type options struct {
	repo, label, add, remove string
	since                    string
	project                  int
	forward                  bool
}

// flags splits args into the flags, wherever they are, and the rest.
func flags(args []string) (options, []string, error) {
	var o options
	fs := flag.NewFlagSet("tingfinn issue", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	fs.StringVar(&o.repo, "repo", "", "")
	fs.IntVar(&o.project, "project", 0, "")
	fs.StringVar(&o.label, "label", "", "")
	fs.StringVar(&o.add, "add", "", "")
	fs.StringVar(&o.remove, "remove", "", "")
	fs.StringVar(&o.since, "since", "", "")
	fs.BoolVar(&o.forward, "forward", false, "")
	var rest []string
	for {
		if err := fs.Parse(args); err != nil {
			return o, rest, err
		}
		if args = fs.Args(); len(args) == 0 {
			return o, rest, nil
		}
		rest, args = append(rest, args[0]), args[1:]
	}
}

type action func(context.Context, tracker.Tracker) (any, error)

// change is what a write prints.
type change struct {
	Ref      tracker.Ref       `json:"ref"`
	Status   tracker.Status    `json:"status,omitempty"`
	Priority *tracker.Priority `json:"priority,omitempty"`
	Changed  bool              `json:"changed"`
}

func parse(args []string) (action, int, error) {
	o, rest, err := flags(args)
	if err != nil {
		return nil, 0, err
	}
	if len(rest) == 0 {
		return nil, 0, errors.New("no command")
	}
	cmd, rest := rest[0], rest[1:]
	want := map[string]int{"show": 1, "list": 0, "queue": 0, "add-missing": 0, "status": 2, "priority": 2, "label": 1}
	n, known := want[cmd]
	if !known || len(rest) != n {
		return nil, 0, fmt.Errorf("bad command: %s %v", cmd, rest)
	}
	if cmd == "list" {
		return func(ctx context.Context, t tracker.Tracker) (any, error) {
			issues, warning, err := t.List(ctx, o.label)
			return struct {
				Issues  []tracker.Issue `json:"issues"`
				Warning string          `json:"warning,omitempty"`
			}{issues, warning}, err
		}, o.project, nil
	}
	if cmd == "queue" {
		return func(_ context.Context, t tracker.Tracker) (any, error) {
			queue := ""
			if k, ok := t.(interface{ Queue() string }); ok {
				queue = k.Queue()
			}
			return struct {
				Queue string `json:"queue"`
			}{queue}, nil
		}, o.project, nil
	}
	if cmd == "add-missing" {
		var since time.Time
		if o.since != "" {
			if since, err = time.Parse(time.RFC3339, o.since); err != nil {
				return nil, 0, fmt.Errorf("--since %q is not a time like 2026-01-02T15:04:05Z", o.since)
			}
		}
		return func(ctx context.Context, t tracker.Tracker) (any, error) {
			// Only a tracker with a board apart from its issues can miss one.
			added := []tracker.Ref{}
			var err error
			if a, ok := t.(interface {
				AddMissing(context.Context, time.Time) ([]tracker.Ref, error)
			}); ok {
				added, err = a.AddMissing(ctx, since)
			}
			return struct {
				Added []tracker.Ref `json:"added"`
			}{added}, err
		}, o.project, nil
	}
	ref, err := tracker.ParseRef(rest[0])
	if err != nil {
		return nil, 0, err
	}
	var do action
	switch cmd {
	case "show":
		do = func(ctx context.Context, t tracker.Tracker) (any, error) {
			i, warning, err := t.Show(ctx, ref)
			return struct {
				tracker.Issue
				Warning string `json:"warning,omitempty"`
			}{i, warning}, err
		}
	case "status":
		s, ok := tracker.ParseStatus(rest[1])
		if !ok {
			return nil, 0, fmt.Errorf("%q is not a status %v", rest[1], tracker.Statuses)
		}
		do = func(ctx context.Context, t tracker.Tracker) (any, error) {
			if o.forward {
				now, changed, err := tracker.Advance(ctx, t, ref, s)
				return change{Ref: ref, Status: now, Changed: changed}, err
			}
			return change{Ref: ref, Status: s, Changed: true}, t.SetStatus(ctx, ref, s)
		}
	case "priority":
		p, ok := tracker.ParsePriority(rest[1])
		if !ok && rest[1] != "none" {
			return nil, 0, fmt.Errorf("%q is not a priority %v or none", rest[1], tracker.Priorities)
		}
		do = func(ctx context.Context, t tracker.Tracker) (any, error) {
			return change{Ref: ref, Priority: &p, Changed: true}, t.SetPriority(ctx, ref, p)
		}
	case "label":
		if (o.add == "") == (o.remove == "") {
			return nil, 0, errors.New("label takes one of --add <label> and --remove <label>")
		}
		do = func(ctx context.Context, t tracker.Tracker) (any, error) {
			if o.add != "" {
				return change{Ref: ref, Changed: true}, t.AddLabel(ctx, ref, o.add)
			}
			return change{Ref: ref, Changed: true}, t.RemoveLabel(ctx, ref, o.remove)
		}
	}
	return do, o.project, nil
}
