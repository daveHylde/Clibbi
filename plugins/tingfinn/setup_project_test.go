package main_test

// setup-project.sh runs against a stand-in gh: this test binary, linked as
// "gh" on PATH, keeping its GitHub in the file $FAKE_GH.

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

type option struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Color       string `json:"color"`
	Description string `json:"description"`
}

type field struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	DataType string   `json:"dataType"`
	Options  []option `json:"options"`
}

type project struct {
	ID     string  `json:"id"`
	Number int     `json:"number"`
	Closed bool    `json:"closed"`
	URL    string  `json:"url"`
	Fields []field `json:"fields"`
}

type issue struct {
	Number int
	Labels []string
	On     bool
	// Status and Priority are option IDs, so dropping an option loses them.
	Status, Priority string
}

type github struct {
	Scopes   string
	Projects []project // those linked to the repo
	Issues   []*issue
	Writes   []string
	IDs      int
}

func TestMain(m *testing.M) {
	if file := os.Getenv("FAKE_GH"); file != "" && filepath.Base(os.Args[0]) == "gh" {
		if err := fakeGH(file, os.Args[1:]); err != nil {
			fmt.Fprintln(os.Stderr, "gh:", err)
			os.Exit(1)
		}
		os.Exit(0)
	}
	os.Exit(m.Run())
}

func load(file string) (*github, error) {
	b, err := os.ReadFile(file)
	if err != nil {
		return nil, err
	}
	g := &github{}
	return g, json.Unmarshal(b, g)
}

func save(file string, g *github) error {
	b, err := json.Marshal(g)
	if err != nil {
		return err
	}
	return os.WriteFile(file, b, 0o600)
}

func (g *github) id(kind string) string {
	g.IDs++
	return kind + strconv.Itoa(g.IDs)
}

func (g *github) options(in []option) []option {
	for i := range in {
		if in[i].ID == "" {
			in[i].ID = g.id("O")
		}
	}
	return in
}

func fakeGH(file string, args []string) error {
	g, err := load(file)
	if err != nil {
		return err
	}
	switch call := strings.Join(args, " "); {
	case call == "api -i user":
		fmt.Printf("HTTP/2.0 200 OK\r\nX-Oauth-Scopes: %s\r\n\r\n{}\n", g.Scopes)
		return nil
	case strings.HasPrefix(call, "repo view "):
		fmt.Println(`{"id":"R","name":"app","nameWithOwner":"me/app","owner":{"id":"U","login":"me"}}`)
		return nil
	case call != "api graphql --input -":
		return fmt.Errorf("unexpected call: %s", call)
	}
	var req struct {
		Query     string
		Variables struct {
			Owner, Name, After, Project, Content, Item, Field, Option, Title, Repository string
			Options                                                                      []option
		}
	}
	body, err := io.ReadAll(os.Stdin)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(body, &req); err != nil {
		return err
	}
	v := req.Variables
	wrote := func(what string) { g.Writes = append(g.Writes, what) }
	var data any
	switch q := req.Query; {
	case strings.Contains(q, "projectsV2("):
		data = obj{"repository": obj{"projectsV2": obj{"nodes": wire(g.Projects)}}}
	case strings.Contains(q, "createProjectV2("):
		if v.Repository != "R" {
			return fmt.Errorf("project not linked to the repo: %q", v.Repository)
		}
		wrote("create project " + v.Title)
		p := project{ID: g.id("P"), Number: 7, URL: "https://github.com/orgs/o/projects/7", Fields: []field{
			{ID: "FT", Name: "Title", DataType: "TITLE"},
			{ID: "FS", Name: "Status", DataType: "SINGLE_SELECT", Options: g.options([]option{
				{Name: "Todo", Color: "GREEN"}, {Name: "In Progress", Color: "YELLOW"}, {Name: "Done", Color: "PURPLE"}})},
		}}
		g.Projects = append(g.Projects, p)
		data = obj{"createProjectV2": obj{"projectV2": wire([]project{p})[0]}}
	case strings.Contains(q, "createProjectV2Field("):
		wrote("create field " + v.Name)
		f := field{ID: g.id("F"), Name: v.Name, DataType: "SINGLE_SELECT", Options: g.options(v.Options)}
		p := g.project(v.Project)
		p.Fields = append(p.Fields, f)
		data = obj{"createProjectV2Field": obj{"projectV2Field": f}}
	case strings.Contains(q, "updateProjectV2Field("):
		wrote("update field " + v.Field)
		for pi := range g.Projects {
			for fi := range g.Projects[pi].Fields {
				f := &g.Projects[pi].Fields[fi]
				if f.ID != v.Field {
					continue
				}
				f.Options = g.options(v.Options)
				gone := func(id string) bool {
					return !slices.ContainsFunc(f.Options, func(o option) bool { return o.ID == id })
				}
				for _, i := range g.Issues {
					if f.Name == "Status" && gone(i.Status) {
						i.Status = ""
					}
					if f.Name == "Priority" && gone(i.Priority) {
						i.Priority = ""
					}
				}
				data = obj{"updateProjectV2Field": obj{"projectV2Field": f}}
			}
		}
	case strings.Contains(q, "issues("):
		// One issue a page, so that paging is exercised.
		n, _ := strconv.Atoi(v.After)
		nodes := []any{}
		if n < len(g.Issues) {
			i := g.Issues[n]
			labels, items := []any{}, []any{}
			for _, l := range i.Labels {
				labels = append(labels, obj{"name": l})
			}
			if i.On {
				var status any
				if i.Status != "" {
					status = obj{"optionId": i.Status}
				}
				items = append(items, obj{"id": "IT" + strconv.Itoa(i.Number), "project": obj{"id": g.open().ID}, "status": status})
			}
			nodes = append(nodes, obj{"id": strconv.Itoa(i.Number), "number": i.Number,
				"labels": obj{"nodes": labels}, "projectItems": obj{"nodes": items}})
		}
		data = obj{"repository": obj{"issues": obj{
			"pageInfo": obj{"hasNextPage": n+1 < len(g.Issues), "endCursor": strconv.Itoa(n + 1)}, "nodes": nodes}}}
	case strings.Contains(q, "addProjectV2ItemById("):
		wrote("add " + v.Content)
		g.issue(v.Content).On = true
		data = obj{"addProjectV2ItemById": obj{"item": obj{"id": "IT" + v.Content}}}
	case strings.Contains(q, "updateProjectV2ItemFieldValue("):
		wrote("set " + v.Item)
		g.issue(strings.TrimPrefix(v.Item, "IT")).Status = v.Option
		data = obj{"updateProjectV2ItemFieldValue": obj{}}
	default:
		return fmt.Errorf("unexpected query: %s", q)
	}
	if err := json.NewEncoder(os.Stdout).Encode(obj{"data": data}); err != nil {
		return err
	}
	return save(file, g)
}

type obj = map[string]any

// wire is projects as GraphQL answers them.
func wire(ps []project) []any {
	out := []any{}
	for _, p := range ps {
		out = append(out, obj{"id": p.ID, "number": p.Number, "closed": p.Closed, "url": p.URL, "fields": obj{"nodes": p.Fields}})
	}
	return out
}

func (g *github) open() project {
	return g.Projects[slices.IndexFunc(g.Projects, func(p project) bool { return !p.Closed })]
}

func (g *github) project(id string) *project {
	i := slices.IndexFunc(g.Projects, func(p project) bool { return p.ID == id })
	return &g.Projects[i]
}

func (g *github) issue(number string) *issue {
	i := slices.IndexFunc(g.Issues, func(i *issue) bool { return strconv.Itoa(i.Number) == number })
	return g.Issues[i]
}

// name is the name of the option id in any field.
func (g *github) name(id string) string {
	for _, p := range g.Projects {
		for _, f := range p.Fields {
			for _, o := range f.Options {
				if o.ID == id {
					return o.Name
				}
			}
		}
	}
	return ""
}

type run struct {
	out  string
	code int
}

// setup runs setup-project.sh in dir on g, and returns what g is afterwards.
func setup(t *testing.T, dir string, g *github) (run, *github) {
	t.Helper()
	script, err := filepath.Abs("setup-project.sh")
	if err != nil {
		t.Fatal(err)
	}
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	tmp := t.TempDir()
	if err := os.Symlink(self, filepath.Join(tmp, "gh")); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(tmp, "github.json")
	g.Writes = nil
	if err := save(file, g); err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command("bash", script)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "FAKE_GH="+file, "PATH="+tmp+string(os.PathListSeparator)+os.Getenv("PATH"),
		"GIT_CEILING_DIRECTORIES="+os.TempDir())
	out, err := cmd.CombinedOutput()
	if cmd.ProcessState == nil {
		t.Fatal(err)
	}
	after, err := load(file)
	if err != nil {
		t.Fatal(err)
	}
	return run{string(out), cmd.ProcessState.ExitCode()}, after
}

func ok(t *testing.T, r run) {
	t.Helper()
	if r.code != 0 {
		t.Fatalf("exit %d: %s", r.code, r.out)
	}
}

// fields are the project's fields called name, as tingfinn finds them.
func fields(p project, name string) []field {
	var out []field
	for _, f := range p.Fields {
		if strings.EqualFold(f.Name, name) {
			out = append(out, f)
		}
	}
	return out
}

// readsAs checks that the field has one option for each of want, as parse reads it.
func readsAs[T ~string](t *testing.T, p project, name string, parse func(string) (T, bool), want []T) {
	t.Helper()
	fs := fields(p, name)
	if len(fs) != 1 || fs[0].DataType != "SINGLE_SELECT" {
		t.Fatalf("%s fields: %+v", name, fs)
	}
	var got []T
	for _, o := range fs[0].Options {
		if v, ok := parse(o.Name); ok {
			got = append(got, v)
		}
	}
	if !slices.Equal(got, want) {
		t.Errorf("%s options read as %v, want %v", name, got, want)
	}
}

func allScopes(issues ...*issue) *github {
	return &github{Scopes: "gist, project, repo", Issues: issues}
}

func TestSetupProjectFirstRunThenNothing(t *testing.T) {
	r, g := setup(t, t.TempDir(), allScopes(
		&issue{Number: 1, Labels: []string{"ready-for-agent"}},
		&issue{Number: 2, Labels: []string{"bug"}},
	))
	ok(t, r)
	if len(g.Projects) != 1 {
		t.Fatalf("projects: %+v", g.Projects)
	}
	p := g.Projects[0]
	readsAs(t, p, "Status", tracker.ParseStatus, tracker.Statuses)
	readsAs(t, p, "Priority", tracker.ParsePriority, tracker.Priorities)
	for n, want := range []string{"Todo", "Backlog"} {
		if i := g.Issues[n]; !i.On || g.name(i.Status) != want || i.Priority != "" {
			t.Errorf("issue %d: %+v (status %q), want %s", i.Number, i, g.name(i.Status), want)
		}
	}
	if !strings.Contains(r.out, p.URL) {
		t.Errorf("no project URL: %s", r.out)
	}

	r, again := setup(t, t.TempDir(), g)
	ok(t, r)
	if len(again.Writes) != 0 {
		t.Errorf("second run wrote: %v", again.Writes)
	}
}

func TestSetupProjectKeepsWhatIsSet(t *testing.T) {
	g := allScopes(
		&issue{Number: 1, Labels: []string{"ready-for-agent"}, On: true, Status: "doing", Priority: "high"},
		&issue{Number: 2, On: true, Status: "blocked"},
		&issue{Number: 3, Labels: []string{"Ready-For-Agent"}, On: true},
		&issue{Number: 4},
	)
	g.Projects = []project{
		{ID: "OLD", Number: 1, Closed: true},
		{ID: "P", Number: 2, Fields: []field{
			{ID: "FS", Name: "status", DataType: "SINGLE_SELECT", Options: []option{
				{ID: "blocked", Name: "Blocked", Color: "RED", Description: "stuck"},
				{ID: "doing", Name: "in_progress", Color: "PINK"}}},
			{ID: "FP", Name: "Priority", DataType: "SINGLE_SELECT", Options: []option{{ID: "high", Name: "High", Color: "RED"}}},
		}},
		{ID: "LATER", Number: 3},
	}
	r, g := setup(t, t.TempDir(), g)
	ok(t, r)
	if len(g.Projects) != 3 || len(g.Projects[0].Fields)+len(g.Projects[2].Fields) != 0 {
		t.Fatalf("not the lowest-numbered open project: %+v", g.Projects)
	}
	p := g.Projects[1]
	readsAs(t, p, "Status", tracker.ParseStatus, tracker.Statuses)
	readsAs(t, p, "Priority", tracker.ParsePriority, tracker.Priorities)
	for n, want := range []string{"in_progress", "Blocked", "Todo", "Backlog"} {
		if i := g.Issues[n]; g.name(i.Status) != want {
			t.Errorf("issue %d has status %q, want %q", i.Number, g.name(i.Status), want)
		}
	}
	if g.Issues[0].Priority != "high" {
		t.Errorf("priority lost: %+v", g.Issues[0])
	}
	want := option{ID: "blocked", Name: "Blocked", Color: "RED", Description: "stuck"}
	if opts := fields(p, "Status")[0].Options; !slices.Contains(opts, want) {
		t.Errorf("own option changed: %+v", opts)
	}
}

func TestSetupProjectUsesTheTriageLabel(t *testing.T) {
	dir := t.TempDir()
	if out, err := exec.Command("git", "-C", dir, "init", "-q").CombinedOutput(); err != nil {
		t.Fatal(string(out))
	}
	doc := filepath.Join(dir, "docs", "agents", "triage-labels.md")
	if err := os.MkdirAll(filepath.Dir(doc), 0o700); err != nil {
		t.Fatal(err)
	}
	table := "| Role | Ours | Meaning |\n| --- | --- | --- |\n| `ready-for-agent` | `agent ok` | go |\n"
	if err := os.WriteFile(doc, []byte(table), 0o600); err != nil {
		t.Fatal(err)
	}
	// From below the root: the doc is the checkout's.
	r, g := setup(t, filepath.Dir(doc), allScopes(
		&issue{Number: 1, Labels: []string{"agent ok"}},
		&issue{Number: 2, Labels: []string{"ready-for-agent"}},
	))
	ok(t, r)
	for n, want := range []string{"Todo", "Backlog"} {
		if i := g.Issues[n]; g.name(i.Status) != want {
			t.Errorf("issue %d has status %q, want %q", i.Number, g.name(i.Status), want)
		}
	}
}

func TestSetupProjectWithoutTheScope(t *testing.T) {
	for _, scopes := range []string{"gist, repo", "read:project, repo"} {
		g := allScopes(&issue{Number: 1})
		g.Scopes = scopes
		r, g := setup(t, t.TempDir(), g)
		if r.code == 0 || !strings.Contains(r.out, "gh auth refresh -s project") || len(g.Writes) != 0 {
			t.Errorf("%s: exit %d, writes %v: %s", scopes, r.code, g.Writes, r.out)
		}
	}
}

func TestSetupProjectRefusesAnotherKindOfField(t *testing.T) {
	g := allScopes(&issue{Number: 1})
	g.Projects = []project{{ID: "P", Number: 1, Fields: []field{{ID: "F", Name: "Priority", DataType: "TEXT"}}}}
	r, g := setup(t, t.TempDir(), g)
	if r.code == 0 || !strings.Contains(r.out, "Priority") || len(g.Writes) != 0 {
		t.Errorf("exit %d, writes %v: %s", r.code, g.Writes, r.out)
	}
}
