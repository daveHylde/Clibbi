// Command tingfinn is the repo's work board beside herr-nilsson: one repo's
// agent sessions, open PRs, merge train and what waits on you, live in one
// terminal screen; `tingfinn snapshot` prints it once as text.
package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"

	tea "github.com/charmbracelet/bubbletea"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/dash"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/nilsson"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/train"
)

func main() {
	args, snapshot := os.Args[1:], false
	if len(args) > 0 && args[0] == "snapshot" {
		args, snapshot = args[1:], true
	}
	fs := flag.NewFlagSet("tingfinn", flag.ExitOnError)
	fs.Usage = func() {
		fmt.Fprintln(fs.Output(), "usage: tingfinn [snapshot] [flags]\n\nsnapshot prints the board once as plain text and exits.")
		fs.PrintDefaults()
	}
	repo := fs.String("repo", "", "repository as owner/name (default: the current directory's)")
	path := fs.String("nilsson", "", "the board's curated JSON, written by lille-gubben (schema: README.md)")
	fs.StringVar(path, "nilson", "", "old name of --nilsson, removed in the next release")
	script := fs.String("train", "", "merge-train.sh to run as this dashboard's child, reporting to lille-gubben (run from the repo's checkout)")
	remind := fs.Duration("remind", 2*time.Hour, "re-ping the user about the first waiting item this often while it waits (0 = never)")
	fs.Parse(args)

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
	if snapshot {
		fmt.Print(dash.Snapshot(gh.New(gh.ExecRunner{}, name), name, *path, nilsson.Herdr{Run: nilsson.ExecHerdr}))
		return
	}
	m := dash.New(gh.New(gh.ExecRunner{}, name), name, *path)
	if *remind > 0 {
		m.Remind = &dash.Reminder{Every: *remind}
	}
	p := tea.NewProgram(m, tea.WithAltScreen())
	stopTrain := func() {}
	if *script != "" {
		m.RunsTrain = true
		stopTrain = runTrain(*script, name, p)
	}
	_, err = p.Run()
	stopTrain()
	fmt.Print("\x1b[?7h") // the view turns line wrap off; give the terminal it back
	if err != nil {
		fmt.Fprintln(os.Stderr, "tingfinn:", err)
		os.Exit(1)
	}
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
	cfg := train.Config{Script: script, Notify: nilsson.LilleGubbenAgent(repo), Dir: dir,
		Log: filepath.Join(state, "train.log"), Retry: 30 * time.Second}
	cx, cancel := context.WithCancel(context.Background())
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		train.Supervise(cx, cfg, func(s string) { p.Send(dash.Notice(s)) })
	}()
	return func() { cancel(); wg.Wait() }
}
