package issue

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// fake is gh: it answers each call with the first reply whose key the call
// contains, and fails a call no reply matches.
type fake struct {
	calls   []string
	replies []reply
}

type reply struct {
	key, out string
	err      error
}

func (f *fake) Run(_ context.Context, args ...string) ([]byte, error) {
	j := strings.Join(args, " ")
	f.calls = append(f.calls, j)
	for _, r := range f.replies {
		if strings.Contains(j, r.key) {
			return []byte(r.out), r.err
		}
	}
	return nil, errors.New("unexpected call: " + j)
}

// writes is the calls that change something.
func (f *fake) writes() []string {
	var out []string
	for _, c := range f.calls {
		if strings.Contains(c, "mutation") || strings.HasPrefix(c, "issue edit") {
			out = append(out, c)
		}
	}
	return out
}

var errScope = errors.New("gh api graphql: exit status 1: gh: Your token has not been granted the required scopes to execute this query. The 'projectsV2' field requires one of the following scopes: ['read:project']")

const projectsJSON = `{"data":{"repository":{"projectsV2":{"nodes":[` +
	`{"id":"P1","number":1,"closed":true},` +
	`{"id":"P3","number":3,"closed":false,"fields":{"nodes":[{},` +
	`{"id":"FS","name":"Status","options":[{"id":"sb","name":"Backlog"},{"id":"st","name":"Todo"},{"id":"sp","name":"In progress"},` +
	`{"id":"sr","name":"Review"},{"id":"sd","name":"Ready to deploy"},{"id":"sx","name":"Done"},{"id":"sw","name":"Won't do"}]},` +
	`{"id":"FP","name":"Priority","options":[{"id":"pc","name":"Critical"},{"id":"ph","name":"HIGH"},{"id":"pm","name":"Medium"},{"id":"pl","name":"Low"}]}]}},` +
	`{"id":"P4","number":4,"closed":false}]}}}}`

var projects = reply{key: "projectsV2(", out: projectsJSON}

// ghIssue is an issue as GitHub answers it; extra overrides fields.
func ghIssue(n int, extra string) string {
	s := fmt.Sprintf(`"id":"I%d","number":%d,"title":"T%d","url":"https://github.com/o/r/issues/%d","state":"OPEN","updatedAt":"2026-01-02T03:04:05Z"`, n, n, n, n)
	if extra != "" {
		s += "," + extra
	}
	return "{" + s + "}"
}

func oneIssue(n int, extra string) reply {
	return reply{key: "issue(number:$number)", out: `{"data":{"repository":{"issue":` + ghIssue(n, extra) + `}}}`}
}

// onProject is an issue's item on project P3.
func onProject(status, priority string) string {
	return `"projectItems":{"nodes":[{"id":"ITOTHER","project":{"id":"P4"},"status":{"name":"Done"}},` +
		`{"id":"IT","project":{"id":"P3"},"status":{"name":"` + status + `"},"priority":{"name":"` + priority + `"}}]}`
}

func run(f *fake, args ...string) (stdout, stderr string, code int) {
	var o, e strings.Builder
	code = Run(context.Background(), args, func(project int) (tracker.Tracker, error) {
		c := gh.New(f, "o/r")
		c.Project = project
		return c, nil
	}, &o, &e)
	return o.String(), e.String(), code
}

// ok runs args, which must succeed, and decodes the JSON it prints.
func ok(t *testing.T, f *fake, args ...string) map[string]any {
	t.Helper()
	out, errs, code := run(f, args...)
	if code != 0 {
		t.Fatalf("%v: exit %d: %s", args, code, errs)
	}
	var m map[string]any
	if err := json.Unmarshal([]byte(out), &m); err != nil {
		t.Fatalf("%v: %v in %q", args, err, out)
	}
	return m
}

func obj(t *testing.T, s string) (m map[string]any) {
	t.Helper()
	if err := json.Unmarshal([]byte(s), &m); err != nil {
		t.Fatal(err)
	}
	return m
}

func TestBadArgumentsCallNothing(t *testing.T) {
	for _, args := range [][]string{
		{"show", "abc"}, {"show", "#5"}, {"show", "0"}, {"show", "ABC-"}, {"show", "abc-2"}, {"show"},
		{"status", "x5", "todo"}, {"status", "5", "doing"}, {"priority", "5x", "high"}, {"priority", "5", "urgent"},
		{"label", "nope", "--add", "a"}, {"label", "5"}, {"label", "5", "--add", "a", "--remove", "b"},
		{"list", "5"}, {"close", "5"}, {},
	} {
		f := &fake{}
		var opened bool
		var o, e strings.Builder
		code := Run(context.Background(), args, func(int) (tracker.Tracker, error) {
			opened = true
			return gh.New(f, "o/r"), nil
		}, &o, &e)
		if code == 0 || e.Len() == 0 || o.Len() != 0 || opened || len(f.calls) != 0 {
			t.Errorf("%v: code %d, opened %v, calls %v, stderr %q", args, code, opened, f.calls, e.String())
		}
	}
}

func TestShow(t *testing.T) {
	f := &fake{replies: []reply{projects, oneIssue(5, onProject("in Progress", "high")+
		`,"labels":{"nodes":[{"name":"bug"}]},"parent":{"number":2,"repository":{"nameWithOwner":"o/r"}},`+
		`"blockedBy":{"nodes":[{"number":3,"state":"OPEN","repository":{"nameWithOwner":"o/r"}},`+
		`{"number":4,"state":"CLOSED","repository":{"nameWithOwner":"o/r"}},{"number":6,"state":"OPEN","repository":{"nameWithOwner":"o/other"}}]}`)}}
	got := ok(t, f, "show", "5")
	want := obj(t, `{"ref":"5","title":"T5","url":"https://github.com/o/r/issues/5","open":true,"status":"in_progress",`+
		`"priority":"high","labels":["bug"],"parent":"2","blockers":["3","o/other#6"],"updated":"2026-01-02T03:04:05Z"}`)
	if !reflect.DeepEqual(got, want) {
		t.Errorf("show = %v\nwant %v", got, want)
	}
}

func TestShowClosed(t *testing.T) {
	for reason, status := range map[string]string{"COMPLETED": "done", "NOT_PLANNED": "wont_do"} {
		f := &fake{replies: []reply{projects, oneIssue(5, onProject("Todo", "Low")+`,"state":"CLOSED","stateReason":"`+reason+`"`)}}
		got := ok(t, f, "show", "5")
		if got["open"] != false || got["status"] != status || got["priority"] != "low" {
			t.Errorf("%s: %v", reason, got)
		}
	}
}

func TestShowWithoutProject(t *testing.T) {
	for name, r := range map[string]reply{
		"not on the project": {key: "projectsV2(", out: projectsJSON},
		"no project":         {key: "projectsV2(", out: `{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P1","number":1,"closed":true}]}}}}`},
		"no scope":           {key: "projectsV2(", err: errScope},
	} {
		f := &fake{replies: []reply{r, oneIssue(5, "")}}
		got := ok(t, f, "show", "5")
		warning, _ := got["warning"].(string)
		if got["status"] != "backlog" || got["priority"] != "" || got["title"] != "T5" {
			t.Errorf("%s: %v", name, got)
		}
		if want := name != "not on the project"; (warning != "") != want || want && !strings.Contains(warning, "setup-project.sh") {
			t.Errorf("%s: warning %q", name, warning)
		}
		if name == "no scope" && !strings.Contains(warning, "gh auth refresh -s project") {
			t.Errorf("warning %q", warning)
		}
		for _, c := range f.calls {
			if name != "not on the project" && strings.Contains(c, "projectItems") {
				t.Errorf("%s: asked for project items: %s", name, c)
			}
		}
	}
}

// page is one page of a GraphQL connection; next is the next page's cursor.
func page(path, next string, nodes []string) string {
	s := `{"pageInfo":{"hasNextPage":` + fmt.Sprint(next != "") + `,"endCursor":"` + next + `"},"nodes":[` + strings.Join(nodes, ",") + `]}`
	if path == "items" {
		return `{"data":{"repository":{"projectV2":{"items":` + s + `}}}}`
	}
	return `{"data":{"repository":{"issues":` + s + `}}}`
}

func item(n int, repo, status, priority string) string {
	return fmt.Sprintf(`{"content":{"number":%d,"repository":{"nameWithOwner":"%s"}},"status":{"name":"%s"},"priority":{"name":"%s"}}`, n, repo, status, priority)
}

// list runs `issue list` and returns its issues by ref, and its warning.
func list(t *testing.T, f *fake, args ...string) (map[string]map[string]any, int, string) {
	t.Helper()
	got := ok(t, f, append([]string{"list"}, args...)...)
	by := map[string]map[string]any{}
	all := got["issues"].([]any)
	for _, i := range all {
		m := i.(map[string]any)
		by[m["ref"].(string)] = m
	}
	warning, _ := got["warning"].(string)
	return by, len(all), warning
}

func TestListReadsEveryPage(t *testing.T) {
	var first, firstItems []string
	for n := 1; n <= 100; n++ {
		first = append(first, ghIssue(n, ""))
		firstItems = append(firstItems, item(n, "o/r", "Todo", "Low"))
	}
	f := &fake{replies: []reply{
		projects,
		{key: "after=i2", out: page("issues", "", []string{ghIssue(101, `"labels":{"nodes":[{"name":"Bug"}]}`), ghIssue(102, "")})},
		{key: "issues(", out: page("issues", "i2", first)},
		{key: "after=p2", out: page("items", "", []string{item(101, "o/r", "Ready_Deploy", "Critical"), item(102, "o/other", "Done", "Low"), `{"content":{}}`})},
		{key: "items(", out: page("items", "p2", firstItems)},
	}}
	by, n, warning := list(t, f)
	if n != 102 || warning != "" {
		t.Fatalf("%d issues, warning %q", n, warning)
	}
	if by["100"]["status"] != "todo" || by["101"]["status"] != "ready_deploy" || by["101"]["priority"] != "critical" {
		t.Errorf("100 = %v, 101 = %v", by["100"], by["101"])
	}
	if by["102"]["status"] != "backlog" || by["102"]["priority"] != "" {
		t.Errorf("another repo's item taken: %v", by["102"])
	}
	if by, n, _ := list(t, f, "--label", "bug"); n != 1 || by["101"] == nil {
		t.Errorf("--label bug: %v", by)
	}
}

func TestListKeepsAnotherReposBlocker(t *testing.T) {
	f := &fake{replies: []reply{{key: "projectsV2(", err: errScope}, {key: "issues(", out: page("issues", "", []string{ghIssue(1,
		`"blockedBy":{"nodes":[{"number":6,"state":"OPEN","repository":{"nameWithOwner":"o/other"}}]}`)})}}}
	if by, _, _ := list(t, f); !reflect.DeepEqual(by["1"]["blockers"], []any{"o/other#6"}) {
		t.Errorf("blockers = %v", by["1"]["blockers"])
	}
}

func TestListWithoutProject(t *testing.T) {
	for name, r := range map[string]reply{
		"no project": {key: "projectsV2(", out: `{"data":{"repository":{"projectsV2":{"nodes":[]}}}}`},
		"no scope":   {key: "projectsV2(", err: errScope},
	} {
		f := &fake{replies: []reply{r, {key: "issues(", out: page("issues", "", []string{ghIssue(1, "")})}}}
		by, n, warning := list(t, f)
		if n != 1 || by["1"]["status"] != "backlog" || !strings.Contains(warning, "setup-project.sh") {
			t.Errorf("%s: %v, warning %q", name, by, warning)
		}
	}
}

func TestEmptyListIsAnArray(t *testing.T) {
	f := &fake{replies: []reply{{key: "projectsV2(", err: errScope}, {key: "issues(", out: page("issues", "", nil)}}}
	if _, n, _ := list(t, f); n != 0 {
		t.Errorf("n = %d", n)
	}
}

func TestProjectFlag(t *testing.T) {
	f := &fake{replies: []reply{projects, oneIssue(5, onProject("Todo", "Low"))}}
	if got := ok(t, f, "show", "5", "--project", "4"); got["status"] != "done" {
		t.Errorf("project 4: %v", got)
	}
	if _, errs, code := run(f, "show", "5", "--project", "9"); code == 0 || !strings.Contains(errs, "9") {
		t.Errorf("unlinked project: %d %q", code, errs)
	}
}

var (
	update = reply{key: "updateProjectV2ItemFieldValue", out: `{"data":{}}`}
	clear_ = reply{key: "clearProjectV2ItemFieldValue", out: `{"data":{}}`}
	add    = reply{key: "addProjectV2ItemById", out: `{"data":{"addProjectV2ItemById":{"item":{"id":"NEW"}}}}`}
)

// wrote checks the writes: each must contain its want's every word.
func wrote(t *testing.T, f *fake, want ...string) {
	t.Helper()
	got := f.writes()
	if len(got) != len(want) {
		t.Fatalf("writes = %q, want %q", got, want)
	}
	for i, w := range want {
		for _, word := range strings.Fields(w) {
			if !strings.Contains(got[i]+" ", word+" ") && !strings.Contains(got[i], word+"(") {
				t.Errorf("write %d = %q, want %q", i, got[i], word)
			}
		}
	}
}

func TestSetStatus(t *testing.T) {
	f := &fake{replies: []reply{projects, oneIssue(5, onProject("Todo", "Low")), update}}
	got := ok(t, f, "status", "5", "ready_deploy")
	if got["ref"] != "5" || got["status"] != "ready_deploy" || got["changed"] != true {
		t.Errorf("got %v", got)
	}
	wrote(t, f, "updateProjectV2ItemFieldValue project=P3 item=IT field=FS option=sd")
}

func TestSetAddsTheIssueFirst(t *testing.T) {
	f := &fake{replies: []reply{projects, oneIssue(5, ""), add, update}}
	ok(t, f, "priority", "5", "high")
	wrote(t, f, "addProjectV2ItemById project=P3 content=I5", "updateProjectV2ItemFieldValue item=NEW field=FP option=ph")
}

func TestClearPriority(t *testing.T) {
	f := &fake{replies: []reply{projects, oneIssue(5, onProject("Todo", "Low")), clear_}}
	if got := ok(t, f, "priority", "5", "none"); got["priority"] != "" {
		t.Errorf("got %v", got)
	}
	wrote(t, f, "clearProjectV2ItemFieldValue project=P3 item=IT field=FP")
}

func TestForward(t *testing.T) {
	closed := `,"state":"CLOSED","stateReason":`
	for _, c := range []struct {
		name, issue, to, status string
		changed                 bool
	}{
		{"further", onProject("Todo", ""), "review", "review", true},
		{"same", onProject("Review", ""), "review", "review", false},
		{"back", onProject("Ready to deploy", ""), "in_progress", "ready_deploy", false},
		{"done", onProject("Done", ""), "review", "done", false},
		{"wont_do", onProject("Won't do", ""), "done", "wont_do", false},
		{"closed", onProject("Todo", "") + closed + `"COMPLETED"`, "done", "done", false},
		{"not planned", onProject("Todo", "") + closed + `"NOT_PLANNED"`, "done", "wont_do", false},
	} {
		f := &fake{replies: []reply{projects, oneIssue(5, c.issue), update}}
		got := ok(t, f, "status", "5", c.to, "--forward")
		if got["status"] != c.status || got["changed"] != c.changed || len(f.writes()) != map[bool]int{true: 1}[c.changed] {
			t.Errorf("%s: %v, writes %q", c.name, got, f.writes())
		}
	}
}

func TestWritesWithoutProjectFail(t *testing.T) {
	cases := map[string][]reply{
		"no scope":   {{key: "projectsV2(", err: errScope}},
		"no project": {{key: "projectsV2(", out: `{"data":{"repository":{"projectsV2":{"nodes":[]}}}}`}},
		"no field":   {{key: "projectsV2(", out: `{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P3","number":3}]}}}}`}},
		"read only":  {projects, {key: "updateProjectV2ItemFieldValue", err: errScope}},
	}
	for name, replies := range cases {
		for _, args := range [][]string{{"status", "5", "todo"}, {"status", "5", "review", "--forward"}, {"priority", "5", "low"}} {
			f := &fake{replies: append(append([]reply{}, replies...), oneIssue(5, onProject("Backlog", "")))}
			out, errs, code := run(f, args...)
			if code == 0 || out != "" || !strings.Contains(errs, "setup-project.sh") || !strings.Contains(errs, "gh auth refresh -s project") {
				t.Errorf("%s %v: code %d, out %q, err %q", name, args, code, out, errs)
			}
			if name != "read only" && len(f.writes()) != 0 {
				t.Errorf("%s %v: wrote %q", name, args, f.writes())
			}
		}
	}
}

func TestShowNoSuchIssue(t *testing.T) {
	f := &fake{replies: []reply{projects, {key: "issue(number:$number)",
		err: errors.New("gh api graphql -f query=…: exit status 1: gh: Could not resolve to an Issue with the number of 9.")}}}
	if _, errs, code := run(f, "show", "9"); code != 1 || errs != "tingfinn issue: no issue 9 in o/r\n" {
		t.Errorf("%d %q", code, errs)
	}
}

func TestLabel(t *testing.T) {
	f := &fake{replies: []reply{{key: "issue edit", out: ""}}}
	ok(t, f, "label", "5", "--add", "needs-human")
	ok(t, f, "label", "--remove", "bug", "5")
	want := []string{"issue edit 5 --add-label needs-human -R o/r", "issue edit 5 --remove-label bug -R o/r"}
	if !reflect.DeepEqual(f.calls, want) {
		t.Errorf("calls = %q", f.calls)
	}
}

func TestTrackKeyOnGitHubFails(t *testing.T) {
	f := &fake{}
	for _, args := range [][]string{{"show", "ABC-22"}, {"status", "ABC-22", "todo"}, {"label", "ABC-22", "--add", "a"}} {
		if _, errs, code := run(f, args...); code == 0 || !strings.Contains(errs, "ABC-22") || len(f.calls) != 0 {
			t.Errorf("%v: %d %q %q", args, code, errs, f.calls)
		}
	}
}

type queued struct{ tracker.Tracker }

func (queued) Queue() string { return "ABC" }

func TestQueueIsTheTrackersAndEmptyOnGitHub(t *testing.T) {
	for want, tr := range map[string]tracker.Tracker{`{"queue":"ABC"}`: queued{}, `{"queue":""}`: gh.New(&fake{}, "o/r")} {
		var out, errs strings.Builder
		code := Run(context.Background(), []string{"queue"}, func(int) (tracker.Tracker, error) { return tr, nil }, &out, &errs)
		if code != 0 || strings.TrimSpace(out.String()) != want {
			t.Errorf("exit %d, %q %q, want %s", code, out.String(), errs.String(), want)
		}
	}
}
