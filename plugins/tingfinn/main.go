// Command tingfinn is a repo's work board: its open issues by priority with
// their agent sessions and PRs, merge train and what waits on you, live in one
// terminal screen; `tingfinn snapshot` prints it once.
package main

import (
	"bufio"
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/x/term"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/dash"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/issue"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/track"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/train"
)

func main() {
	args := os.Args[1:]
	if len(args) > 0 && args[0] == "issue" {
		os.Exit(runIssue(args[1:])) // coverage-ignore: main has no test; issue.Run is tested
	}
	if len(args) > 0 && args[0] == "token" {
		os.Exit(runToken(args[1:])) // coverage-ignore: main has no test; track.Login is tested
	}
	snapshot := len(args) > 0 && args[0] == "snapshot"
	if snapshot {
		args = args[1:]
	}
	fs := flag.NewFlagSet("tingfinn", flag.ExitOnError)
	fs.Usage = func() {
		fmt.Fprintln(fs.Output(), "usage: tingfinn [snapshot] [flags]\n       tingfinn issue <command> [flags]\n       tingfinn token\n\nsnapshot prints the board once as Markdown and exits; issue reads and changes the repo's issues; token saves your Track token.")
		fs.PrintDefaults()
	}
	repo := fs.String("repo", "", "repository as owner/name (default: the current directory's)")
	decisions := fs.String("decisions", "", "herr-nilsson's decisions file (schema: README.md)")                                                                                                // coverage-ignore: main has no test; dash tests drive both paths through New
	sessions := fs.String("sessions", "", "the dispatcher's sessions file (schema: README.md)")                                                                                                 // coverage-ignore: main has no test; dash tests drive both paths through New
	script := fs.String("train", "", "merge-train.sh to run as this board's child, reporting each PR to its owning session, else herr-nilsson (run from the repo's checkout)")                  // coverage-ignore: main has no test
	dispatch := fs.String("dispatch", "", "herr-nilsson's dispatch.sh to run as this board's child, starting the plan's work (needs --decisions and --sessions; run from the repo's checkout)") // coverage-ignore: main has no test
	capacity := fs.String("capacity", "", "herr-nilsson's capacity.sh: show the machine's capacity line on the board")                                                                          // coverage-ignore: main has no test
	attention := fs.String("attention", "", "pb's bin/attention: the sessions it lists in this repo's workspace show under Waiting on you")                                                     // coverage-ignore: main has no test
	project := fs.Int("project", 0, "GitHub project Status and Priority are read from (default: the repo's lowest-numbered open one)")
	fs.String("remind", "", "ignored: the board sends no reminders (pb's attention pings)")
	_ = fs.Parse(args)

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	name, err := gh.New(gh.ExecRunner{}, *repo).ResolveRepo(ctx)
	cancel()
	if err == nil && name == "" {
		err = fmt.Errorf("empty repository name")
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "tingfinn: cannot resolve repository: %v\n(run inside a GitHub repo or pass --repo owner/name)\n", err)
		os.Exit(1)
	}
	client := gh.New(gh.ExecRunner{}, name)
	client.Project = *project
	m := dash.New(client, name, *decisions, *sessions)
	m.CapacityScript = *capacity
	m.AttentionScript = *attention     // coverage-ignore: main has no test; dash tests set it
	if err := onBoard(m); err != nil { // coverage-ignore: main has no test; dash tests set the Track source
		fmt.Fprintln(os.Stderr, "tingfinn:", err)
		os.Exit(1)
	}
	if snapshot {
		fmt.Print(m.Snapshot())
		return
	}
	p := tea.NewProgram(m, tea.WithAltScreen())
	stopTrain, stopDispatch := func() {}, func() {} // coverage-ignore: main has no test
	if *script != "" {
		m.RunsTrain = true
		m.ReadyGate = filepath.Join(filepath.Dir(*script), "ready-gate.sh") // coverage-ignore: main has no test; dash tests set ReadyGate
		stopTrain = runTrain(*script, name, p)
	}
	if *dispatch != "" { // coverage-ignore: main has no test; the supervision is train.Supervise's, tested there
		if *decisions == "" || *sessions == "" { // coverage-ignore: main has no test
			fmt.Fprintln(os.Stderr, "tingfinn: --dispatch needs --decisions and --sessions") // coverage-ignore: main has no test
			os.Exit(2)                                                                       // coverage-ignore: main has no test
		} // coverage-ignore: main has no test
		stopDispatch = runDispatch(*dispatch, name, *decisions, *sessions, p) // coverage-ignore: main has no test
	}
	_, err = p.Run()
	stopDispatch() // coverage-ignore: main has no test
	stopTrain()
	fmt.Print("\x1b[?7h") // the view turns line wrap off; give the terminal it back
	if err != nil {
		fmt.Fprintln(os.Stderr, "tingfinn:", err)
		os.Exit(1)
	}
}

// onBoard fills m's board from Track when the checkout's tracker doc puts the
// repo's issues there. A missing token is the board's to say, not an error here.
func onBoard(m *dash.Model) error { // coverage-ignore: main has no test; track.Find and track.Source are tested
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	b, onTrack, err := track.Find(repoRoot(ctx))
	if err != nil || !onTrack {
		return err
	}
	store, err := track.DefaultStore()
	if err != nil {
		return err
	}
	m.SetSource(&track.Source{Board: b, Store: store})
	return nil
}

// runIssue runs `tingfinn issue args` against the repo's tracker.
func runIssue(args []string) int { // coverage-ignore: main has no test; issue.Run is tested
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	return issue.Run(ctx, args, func(project int) (tracker.Tracker, error) {
		store, err := track.DefaultStore()
		if err != nil {
			return nil, err
		}
		if t, onTrack, err := track.Open(repoRoot(ctx), store, nil); onTrack || err != nil {
			return t, err
		}
		name, err := gh.New(gh.ExecRunner{}, issue.Repo(args)).ResolveRepo(ctx)
		if err == nil && name == "" {
			err = fmt.Errorf("empty repository name")
		}
		if err != nil {
			return nil, fmt.Errorf("cannot resolve repository (run inside a GitHub repo or pass --repo owner/name): %w", err)
		}
		c := gh.New(gh.ExecRunner{}, name)
		c.Project, c.ReadyLabel = project, gh.ReadyLabel(repoRoot(ctx))
		return c, nil
	}, os.Stdout, os.Stderr)
}

// repoRoot is the checkout's top directory, else the current one.
func repoRoot(ctx context.Context) string { // coverage-ignore: main has no test
	out, err := exec.CommandContext(ctx, "git", "rev-parse", "--show-toplevel").Output()
	if err != nil {
		return "."
	}
	return strings.TrimSuffix(string(out), "\n")
}

// runToken runs `tingfinn token`: it saves the user's token for the Track host
// the repo names, read from a hidden prompt.
func runToken(args []string) int { // coverage-ignore: main has no test; track.Login is tested
	// The arguments are not echoed: one of them may be the token.
	if len(args) > 0 {
		fmt.Fprintln(os.Stderr, "usage: tingfinn token\nIt takes no arguments: the token is typed at the prompt.")
		return 2
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	err := func() error {
		b, onTrack, err := track.Find(repoRoot(ctx))
		if err != nil {
			return err
		}
		if !onTrack {
			return errors.New("this repo's tracker doc has no https://<host>/board/<QUEUE> link; run it in a repo whose issues are on Track")
		}
		store, err := track.DefaultStore()
		if err != nil {
			return err
		}
		if !term.IsTerminal(os.Stdin.Fd()) {
			return errors.New("the token is typed at a prompt; run this in a terminal")
		}
		lines := bufio.NewReader(os.Stdin)
		ask := func(prompt string, hidden bool) (string, error) {
			fmt.Fprint(os.Stderr, prompt)
			if hidden {
				b, err := term.ReadPassword(os.Stdin.Fd())
				fmt.Fprintln(os.Stderr)
				return string(b), err
			}
			return lines.ReadString('\n')
		}
		return track.Login{Board: b, Store: store, Ask: ask, Out: os.Stdout, Now: time.Now()}.Run(ctx)
	}()
	if err != nil {
		fmt.Fprintln(os.Stderr, "tingfinn token:", err)
		return 1
	}
	return 0
}

// runTrain starts the merge train under supervision, its notes going to p's
// status line; the func it returns stops the train and waits for it.
func runTrain(script, repo string, p *tea.Program) func() {
	dir, _ := os.Getwd()
	state := nilsson.TrainDir(repo)
	if err := os.MkdirAll(state, 0o755); err != nil {
		fmt.Fprintln(os.Stderr, "tingfinn: merge train:", err)
		return func() {}
	}
	cfg := train.Config{Script: script, Notify: nilsson.NilssonAgent(repo), Dir: dir, // coverage-ignore: main has no test; the train resolves each PR's owner, herr-nilsson the fallback
		Log: filepath.Join(state, "train.log"), Retry: 30 * time.Second}
	return supervise(cfg, p) // coverage-ignore: main has no test
}

// runDispatch starts the dispatcher under the same supervision as the train,
// reporting to herr-nilsson; the func it returns stops it and waits for it.
func runDispatch(script, repo, decisions, sessions string, p *tea.Program) func() { // coverage-ignore: main has no test
	dir, _ := os.Getwd()                                                                // coverage-ignore: main has no test
	if err := os.MkdirAll(filepath.Dir(nilsson.DispatchLog(repo)), 0o755); err != nil { // coverage-ignore: main has no test
		fmt.Fprintln(os.Stderr, "tingfinn: dispatcher:", err) // coverage-ignore: main has no test
		return func() {}                                      // coverage-ignore: main has no test
	}
	return supervise(train.Config{Name: "dispatcher", Script: script, Notify: nilsson.NilssonAgent(repo), // coverage-ignore: main has no test
		Args: []string{"--decisions", decisions, "--sessions", sessions}, Dir: dir, // coverage-ignore: main has no test
		Log: nilsson.DispatchLog(repo), Retry: 30 * time.Second}, p) // coverage-ignore: main has no test
}

// supervise runs cfg's script until the func it returns is called, its notes
// going to p's status line; that func stops it and waits for it.
func supervise(cfg train.Config, p *tea.Program) func() { // coverage-ignore: main has no test; train.Supervise is tested
	cx, cancel := context.WithCancel(context.Background())
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		train.Supervise(cx, cfg, func(s string) { p.Send(dash.Notice(s)) })
	}()
	return func() { cancel(); wg.Wait() }
}
