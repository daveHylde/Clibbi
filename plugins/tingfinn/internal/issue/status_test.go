package issue

import (
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
)

// A write that cannot work until the repo has its project or the token its
// scope exits 3; one that may work later exits 1.
func TestAStatusNoProjectCanHoldExits3(t *testing.T) {
	for name, c := range map[string]struct {
		replies []reply
		code    int
	}{
		"no project": {[]reply{{key: "projectsV2(", out: `{"data":{"repository":{"projectsV2":{"nodes":[]}}}}`}, oneIssue(5, "")}, 3},
		"no scope":   {[]reply{{key: "projectsV2(", err: errScope}, oneIssue(5, "")}, 3},
		"no write scope": {[]reply{projects, oneIssue(5, onProject("Todo", "Low")),
			{key: "mutation", err: errors.New("gh: INSUFFICIENT_SCOPES")}}, 3},
		"a token that may not": {[]reply{{key: "projectsV2(", err: errors.New("gh: Resource not accessible by personal access token")}, oneIssue(5, "")}, 3},
		"a bad token":          {[]reply{{key: "projectsV2(", err: errors.New("gh: HTTP 401: Bad credentials")}}, 1},
		"no network":           {[]reply{projects, oneIssue(5, onProject("Todo", "Low")), {key: "mutation", err: errors.New("dial tcp: timeout")}}, 1},
	} {
		if _, errs, code := run(&fake{replies: c.replies}, "status", "5", "review", "--forward"); code != c.code {
			t.Errorf("%s: exit %d, want %d: %s", name, code, c.code, errs)
		}
	}
}

// open is an issue of the list add-missing reads.
func open(n int, extra string) string { return ghIssue(n, extra) }

func equal(a, b map[string]any) bool { return reflect.DeepEqual(a, b) }

func TestAddMissingPutsOpenIssuesOnTheProjectWithTheirFirstStatus(t *testing.T) {
	const item = `"projectItems":{"nodes":[{"id":"IT","project":{"id":"P3"},"status":{"name":"Review"}}]}`
	f := &fake{replies: []reply{projects,
		{key: "after=c1", out: page("issues", "", []string{open(7, `"projectItems":{"nodes":[{"id":"IT7","project":{"id":"P3"},"status":null}]}`)})},
		{key: "filterBy", out: page("issues", "c1", []string{
			open(5, `"labels":{"nodes":[{"name":"Ready-For-Agent"}]}`), open(6, item), open(8, `"projectItems":{"nodes":[{"id":"X","project":{"id":"P4"}}]}`)})},
		{key: "addProjectV2ItemById", out: `{"data":{"addProjectV2ItemById":{"item":{"id":"NEW"}}}}`},
		{key: "updateProjectV2ItemFieldValue", out: `{"data":{}}`},
	}}
	got := ok(t, f, "add-missing")
	if want := obj(t, `{"added":["5","8","7"]}`); !equal(got, want) {
		t.Errorf("add-missing = %v", got)
	}
	var writes []string
	for _, c := range f.writes() {
		_, vars, _ := strings.Cut(c, "name=r -f owner=o ")
		if vars == "" {
			vars = c[strings.LastIndex(c, "}")+1:]
		}
		writes = append(writes, strings.TrimSpace(vars))
	}
	want := []string{
		"-f project=P3 -f content=I5", "-f project=P3 -f item=NEW -f field=FS -f option=st",
		"-f project=P3 -f content=I8", "-f project=P3 -f item=NEW -f field=FS -f option=sb",
		"-f project=P3 -f item=IT7 -f field=FS -f option=sb",
	}
	if strings.Join(writes, "\n") != strings.Join(want, "\n") {
		t.Errorf("writes:\n%s\nwant:\n%s", strings.Join(writes, "\n"), strings.Join(want, "\n"))
	}
	if strings.Contains(strings.Join(f.calls, "\n"), "since=") {
		t.Errorf("a first read asks for every open issue: %v", f.calls)
	}
}

func TestAddMissingSinceAsksOnlyForWhatChangedAndWritesNothingWhenNoneIsMissing(t *testing.T) {
	f := &fake{replies: []reply{projects, {key: "filterBy", out: page("issues", "", nil)}}}
	got := ok(t, f, "add-missing", "--since", "2026-01-02T03:04:05Z")
	if !equal(got, obj(t, `{"added":[]}`)) || len(f.writes()) != 0 || len(f.calls) != 2 || !strings.Contains(f.calls[1], "since=2026-01-02T03:04:05Z") {
		t.Errorf("%v, calls %v", got, f.calls)
	}
	if _, _, code := run(&fake{}, "add-missing", "--since", "yesterday"); code != 2 {
		t.Errorf("exit %d", code)
	}
}

func TestAddMissingWithoutAProjectExits3(t *testing.T) {
	f := &fake{replies: []reply{{key: "projectsV2(", err: errScope}}}
	if _, errs, code := run(f, "add-missing"); code != 3 || !strings.Contains(errs, "setup-project.sh") {
		t.Errorf("exit %d: %s", code, errs)
	}
}

func TestReadyLabelIsTheTriageDocsElseTheDefault(t *testing.T) {
	root := t.TempDir()
	if got := gh.ReadyLabel(root); got != "ready-for-agent" {
		t.Errorf("without a doc: %q", got)
	}
	doc := filepath.Join(root, "docs", "agents", "triage-labels.md")
	if err := os.MkdirAll(filepath.Dir(doc), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(doc, []byte("| Role | Label |\n| --- | --- |\n| `ready-for-agent` | `agent ok` | x |\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if got := gh.ReadyLabel(root); got != "agent ok" {
		t.Errorf("mapped: %q", got)
	}
}
