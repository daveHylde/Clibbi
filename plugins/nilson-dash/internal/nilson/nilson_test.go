package nilson

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"syscall"
	"testing"
)

func write(t *testing.T, name, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestLoadDocVersion(t *testing.T) {
	d, err := LoadDoc(write(t, "ok.json", `{"version":1,"end_goal":"g","kids":[{"name":"k","issue":3}]}`))
	if err != nil || d.EndGoal != "g" || len(d.Kids) != 1 || d.Kids[0].Issue != 3 {
		t.Fatalf("LoadDoc = %+v, %v", d, err)
	}
	_, err = LoadDoc(write(t, "v2.json", `{"version":2}`))
	if err == nil || !strings.Contains(err.Error(), "schema version 2") {
		t.Fatalf("wrong version err = %v", err)
	}
}

func TestLoadTrain(t *testing.T) {
	if _, ok, err := LoadTrain(filepath.Join(t.TempDir(), "none.json")); ok || err != nil {
		t.Fatalf("missing file: ok=%v err=%v", ok, err)
	}
	live := write(t, "live.json", fmt.Sprintf(`{"version":1,"running":true,"pid":%d,"queue":[{"pr":7,"ci":"running"}],"next":7}`, os.Getpid()))
	tr, ok, err := LoadTrain(live)
	if err != nil || !ok || !tr.Running || tr.Next != 7 || tr.Queue[0].CI != "running" {
		t.Fatalf("live train = %+v ok=%v err=%v", tr, ok, err)
	}
	c := exec.Command("true")
	if err := c.Run(); err != nil {
		t.Fatal(err)
	}
	dead := write(t, "dead.json", fmt.Sprintf(`{"version":1,"running":true,"pid":%d}`, c.Process.Pid))
	if tr, _, _ := LoadTrain(dead); tr.Running {
		t.Fatal("train with a dead pid reports running")
	}
	if _, _, err := LoadTrain(write(t, "v2.json", `{"version":2}`)); err == nil || !strings.Contains(err.Error(), "schema version 2") {
		t.Fatalf("wrong train version err = %v", err)
	}
}

func TestLoadTrainLock(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "status.json")
	// The file claims a stopped train with a live pid: the lock decides.
	if err := os.WriteFile(path, []byte(fmt.Sprintf(`{"version":1,"running":false,"pid":%d}`, os.Getpid())), 0o644); err != nil {
		t.Fatal(err)
	}
	lock, err := os.Create(filepath.Join(dir, "lock"))
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if tr, _, _ := LoadTrain(path); tr.Running {
		t.Fatal("free lock reports running")
	}
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		t.Fatal(err)
	}
	if tr, _, _ := LoadTrain(path); !tr.Running {
		t.Fatal("held lock reports stopped")
	}
}

func fake(resp map[string]string, calls *[]string) Herdr {
	return Herdr{Run: func(_ context.Context, args ...string) ([]byte, error) {
		j := strings.Join(args, " ")
		*calls = append(*calls, j)
		if r, ok := resp[j]; ok {
			return []byte(r), nil
		}
		return nil, fmt.Errorf("unexpected herdr %s", j)
	}}
}

func TestTabs(t *testing.T) {
	var calls []string
	h := fake(map[string]string{
		"--machine box agent list":              `{"result":{"agents":[{"name":"hr-nilson-r","tab_id":"t1","workspace_id":"w2"},{"name":"kid","tab_id":"t2","workspace_id":"w2"},{"name":"other","tab_id":"t9","workspace_id":"w1"}]}}`,
		"--machine box tab list --workspace w2": `{"result":{"tabs":[{"tab_id":"t1","label":"[1] hr-nilson-r","agent_status":"idle"},{"tab_id":"t2","label":"build","agent_status":"working"}]}}`,
	}, &calls)
	got, err := h.Tabs(context.Background(), "box", "o/R")
	if err != nil {
		t.Fatal(err)
	}
	want := []Tab{
		{Machine: "box", ID: "t1", Pos: 1, Label: "hr-nilson-r", Status: "idle", Agents: []string{"hr-nilson-r"}},
		{Machine: "box", ID: "t2", Pos: 2, Label: "build", Status: "working", Agents: []string{"kid"}},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("Tabs =\n%+v\nwant\n%+v", got, want)
	}
}

func TestTabsByWorkspaceLabel(t *testing.T) {
	var calls []string
	h := fake(map[string]string{
		"agent list":              `{"result":{"agents":[]}}`,
		"workspace list":          `{"result":{"workspaces":[{"workspace_id":"w1","label":"[1] other"},{"workspace_id":"w3","label":"[2] r"}]}}`,
		"tab list --workspace w3": `{"result":{"tabs":[{"tab_id":"t5","label":"[4] shell"}]}}`,
	}, &calls)
	got, err := h.Tabs(context.Background(), "", "o/r")
	if err != nil || len(got) != 1 || got[0].ID != "t5" || got[0].Pos != 4 {
		t.Fatalf("Tabs = %+v, %v", got, err)
	}

	calls = nil
	h = fake(map[string]string{
		"agent list":     `{"result":{"agents":[]}}`,
		"workspace list": `{"result":{"workspaces":[]}}`,
	}, &calls)
	if got, err := h.Tabs(context.Background(), "", "o/r"); got != nil || err != nil {
		t.Fatalf("no workspace: %+v, %v", got, err)
	}
}

func TestMachinesAndPrompt(t *testing.T) {
	var calls []string
	h := fake(map[string]string{
		"machine list --json":                   `[{"label":"a","enabled":true},{"label":"b","enabled":false}]`,
		"--machine a agent prompt kid hi there": ``,
	}, &calls)
	ms, err := h.Machines(context.Background())
	if err != nil || !reflect.DeepEqual(ms, []string{"a"}) {
		t.Fatalf("Machines = %v, %v", ms, err)
	}
	if err := h.Prompt(context.Background(), "a", "kid", "hi there"); err != nil {
		t.Fatal(err)
	}
}

func TestNilsonAgentIsLowercase(t *testing.T) {
	if got := NilsonAgent("daveHylde/Clibbi"); got != "hr-nilson-clibbi" {
		t.Fatalf("NilsonAgent = %q, want hr-nilson-clibbi (herdr names are lowercase)", got)
	}
}
