package main_test

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// The board reads the project --project names, as `tingfinn issue` does.
func TestSnapshotReadsTheProjectAsked(t *testing.T) {
	dir := t.TempDir()
	bin := filepath.Join(dir, "tingfinn")
	if out, err := exec.Command("go", "build", "-o", bin, ".").CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	gh := `#!/bin/sh
case "$*" in
  "repo view"*) echo o/r ;;
  *projectsV2*) echo '{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P","number":1},{"id":"Q","number":9}]}}}}' ;;
  *"projectV2(number"*) case "$*" in
    *"number=9 "*) echo '{"data":{"repository":{"projectV2":{"items":{"nodes":[{"content":{"number":1,"repository":{"nameWithOwner":"o/r"}},"status":{"name":"Review"}}]}}}}}' ;;
    *) echo '{"data":{}}' ;;
    esac ;;
  *"states:[OPEN],orderBy:{field:CREATED_AT"*) echo '{"data":{"repository":{"issues":{"nodes":[{"number":1,"title":"Widget","state":"OPEN"}]}}}}' ;;
  *) echo '{"data":{}}' ;;
esac
`
	if err := os.WriteFile(filepath.Join(dir, "gh"), []byte(gh), 0o755); err != nil {
		t.Fatal(err)
	}
	for project, want := range map[string]string{"9": "review", "8": "project 8 is not linked to o/r"} {
		cmd := exec.Command(bin, "snapshot", "--repo", "o/r", "--project", project)
		cmd.Dir = dir
		cmd.Env = []string{"PATH=" + dir + ":/usr/bin:/bin", "HOME=" + dir, "XDG_STATE_HOME=" + dir}
		out, err := cmd.CombinedOutput()
		if err != nil || !strings.Contains(string(out), want) {
			t.Errorf("--project %s: %v, want %q in:\n%s", project, err, want, out)
		}
	}
}
