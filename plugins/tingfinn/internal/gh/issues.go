package gh

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

var _ tracker.Tracker = (*Client)(nil)

// SetupScript is the script that creates the GitHub project Status and
// Priority are read from, and gives the token its scope.
const SetupScript = "setup-project.sh"

const noStatus = "no status or priority: "

const setupHint = "run " + SetupScript + " (after `gh auth refresh -s project`)"

const projectsQuery = `query($owner:String!,$name:String!){repository(owner:$owner,name:$name){` +
	`projectsV2(first:50,orderBy:{field:NUMBER,direction:ASC}){nodes{id number closed ` +
	`fields(first:50){nodes{... on ProjectV2SingleSelectField{id name options{id name}}}}}}}}`

const fieldValues = `status:fieldValueByName(name:$status){... on ProjectV2ItemFieldSingleSelectValue{name}} ` +
	`priority:fieldValueByName(name:$priority){... on ProjectV2ItemFieldSingleSelectValue{name}}`

const issueFields = `id number title url state stateReason updatedAt labels(first:100){nodes{name}} ` +
	`parent{number repository{nameWithOwner}} subIssues(first:100){nodes{number state repository{nameWithOwner}}} blockedBy(first:50){nodes{number state repository{nameWithOwner}}}`

const issuesQuery = `query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){` +
	`issues(first:100,after:$after,states:[OPEN],orderBy:{field:CREATED_AT,direction:DESC}){` +
	`pageInfo{hasNextPage endCursor} nodes{` + issueFields + `}}}}`

const closedQuery = `query($owner:String!,$name:String!,$since:DateTime!,$after:String){repository(owner:$owner,name:$name){` +
	`issues(first:100,after:$after,states:[CLOSED],filterBy:{since:$since}){` +
	`pageInfo{hasNextPage endCursor} nodes{number state stateReason closedAt}}}}`

const itemsQuery = `query($owner:String!,$name:String!,$number:Int!,$status:String!,$priority:String!,$after:String){` +
	`repository(owner:$owner,name:$name){projectV2(number:$number){items(first:100,after:$after){` +
	`pageInfo{hasNextPage endCursor} nodes{content{... on Issue{number repository{nameWithOwner}}} ` + fieldValues + `}}}}}`

// The issue with its project items is asked for only with a project: without
// the scope, projectItems fails the whole query.
const (
	issueQuery = `query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){` +
		`issue(number:$number){` + issueFields + `}}}`
	issueItemsQuery = `query($owner:String!,$name:String!,$number:Int!,$status:String!,$priority:String!){` +
		`repository(owner:$owner,name:$name){issue(number:$number){` + issueFields +
		` subIssues(first:100){nodes{projectItems(first:20){nodes{project{id} ` + fieldValues + `}}}}` +
		` projectItems(first:100){nodes{id project{id} ` + fieldValues + `}}}}}`
)

const (
	addItem = `mutation($project:ID!,$content:ID!){addProjectV2ItemById(input:{projectId:$project,contentId:$content}){item{id}}}`
	setItem = `mutation($project:ID!,$item:ID!,$field:ID!,$option:String!){updateProjectV2ItemFieldValue(input:{` +
		`projectId:$project,itemId:$item,fieldId:$field,value:{singleSelectOptionId:$option}}){clientMutationId}}`
	clearItem = `mutation($project:ID!,$item:ID!,$field:ID!){clearProjectV2ItemFieldValue(input:{` +
		`projectId:$project,itemId:$item,fieldId:$field}){clientMutationId}}`
)

const missingQuery = `query($owner:String!,$name:String!,$status:String!,$since:DateTime,$after:String){` +
	`repository(owner:$owner,name:$name){issues(first:100,after:$after,states:[OPEN],filterBy:{since:$since}){` +
	`pageInfo{hasNextPage endCursor} nodes{id number labels(first:100){nodes{name}} projectItems(first:100){nodes{id project{id} ` +
	`status:fieldValueByName(name:$status){... on ProjectV2ItemFieldSingleSelectValue{name}}}}}}}}`

type project struct {
	ID     string `json:"id"`
	Number int    `json:"number"`
	Closed bool   `json:"closed"`
	Fields struct {
		Nodes []field `json:"nodes"`
	} `json:"fields"`
}

type field struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Options []struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	} `json:"options"`
}

// field is p's single-select field called name, in any case; when p has none,
// one with only that name.
func (p *project) field(name string) field {
	for _, f := range p.Fields.Nodes {
		if strings.EqualFold(f.Name, name) {
			return f
		}
	}
	return field{Name: name}
}

// fieldVars are the variables fieldValues reads.
func (p *project) fieldVars() []string {
	return []string{"-f", "status=" + p.field("Status").Name, "-f", "priority=" + p.field("Priority").Name}
}

type optionValue struct {
	Name string `json:"name"`
}

type values struct {
	Status   *optionValue `json:"status"`
	Priority *optionValue `json:"priority"`
}

// finished reports whether the project calls an item's issue done or won't do.
func (v values) finished() bool {
	if v.Status == nil {
		return false
	}
	s, _ := tracker.ParseStatus(v.Status.Name)
	return s == tracker.Done || s == tracker.WontDo
}

// apply puts an item's status and priority on i; a closed issue keeps the
// status its closing gave it.
func (v values) apply(i *tracker.Issue) {
	if v.Status != nil && i.Open {
		if s, ok := tracker.ParseStatus(v.Status.Name); ok {
			i.Status = s
		}
	}
	if v.Priority != nil {
		i.Priority, _ = tracker.ParsePriority(v.Priority.Name)
	}
}

type repoRef struct {
	NameWithOwner string `json:"nameWithOwner"`
}

type linked struct {
	Number     int     `json:"number"`
	State      string  `json:"state"`
	Repository repoRef `json:"repository"`
}

type ghIssue struct {
	ID          string    `json:"id"`
	Number      int       `json:"number"`
	Title       string    `json:"title"`
	URL         string    `json:"url"`
	State       string    `json:"state"`
	StateReason string    `json:"stateReason"`
	UpdatedAt   time.Time `json:"updatedAt"`
	ClosedAt    time.Time `json:"closedAt"`
	Labels      struct {
		Nodes []optionValue `json:"nodes"`
	} `json:"labels"`
	Parent    *linked `json:"parent"`
	SubIssues struct {
		Nodes []subIssue `json:"nodes"`
	} `json:"subIssues"`
	BlockedBy struct {
		Nodes []linked `json:"nodes"`
	} `json:"blockedBy"`
	ProjectItems struct {
		Nodes []projectItem `json:"nodes"`
	} `json:"projectItems"`
}

type subIssue struct {
	linked
	ProjectItems struct {
		Nodes []projectItem `json:"nodes"`
	} `json:"projectItems"`
}

type projectItem struct {
	ID      string `json:"id"`
	Project struct {
		ID string `json:"id"`
	} `json:"project"`
	values
}

// here reports whether r is this repo, whose issues alone a number refers to.
func (c *Client) here(r repoRef) bool { return strings.EqualFold(r.NameWithOwner, c.Repo) }

func ref(n int) tracker.Ref { return tracker.Ref(strconv.Itoa(n)) }

// issue is g as a tracker.Issue, without what the project says.
func (c *Client) issue(g ghIssue) tracker.Issue {
	i := tracker.Issue{Ref: ref(g.Number), Title: g.Title, URL: g.URL, Open: g.State == "OPEN", Status: tracker.Backlog,
		Labels: []string{}, Blockers: []tracker.Ref{}, Updated: g.UpdatedAt}
	switch {
	case i.Open:
	case g.StateReason == "NOT_PLANNED":
		i.Status = tracker.WontDo
	default:
		i.Status = tracker.Done
	}
	for _, l := range g.Labels.Nodes {
		i.Labels = append(i.Labels, l.Name)
	}
	if p := g.Parent; p != nil && c.here(p.Repository) {
		i.Parent = ref(p.Number)
	}
	for _, s := range g.SubIssues.Nodes {
		i.Progress.Total++
		if s.State != "OPEN" {
			i.Progress.Done++
		}
	}
	for _, b := range g.BlockedBy.Nodes {
		if b.State != "OPEN" {
			continue
		}
		// Dropping another repo's blocker would make i look unblocked.
		r := ref(b.Number)
		if !c.here(b.Repository) {
			r = tracker.Ref(b.Repository.NameWithOwner + "#" + string(r))
		}
		i.Blockers = append(i.Blockers, r)
	}
	return i
}

// noScope reports whether gh refused a call for lack of a token scope, or of a
// fine-grained token's permission.
func noScope(err error) bool {
	return err != nil && slices.ContainsFunc([]string{"required scopes", "INSUFFICIENT_SCOPES", "Resource not accessible by"},
		func(s string) bool { return strings.Contains(err.Error(), s) })
}

// board is the project Status and Priority are on: c.Project, else the repo's
// lowest-numbered open linked one. nil, with the reason as warning, when the
// repo has none or the token may not read it.
func (c *Client) board(ctx context.Context) (*project, string, error) {
	var data struct {
		Repository struct {
			ProjectsV2 struct {
				Nodes []project `json:"nodes"`
			} `json:"projectsV2"`
		} `json:"repository"`
	}
	if err := c.graphQL(ctx, projectsQuery, &data); noScope(err) {
		return nil, noStatus + "the gh token lacks the read:project scope; " + setupHint, nil
	} else if err != nil {
		return nil, "", err
	}
	for _, p := range data.Repository.ProjectsV2.Nodes {
		if c.Project == p.Number || c.Project == 0 && !p.Closed {
			return &p, "", nil
		}
	}
	if c.Project != 0 {
		return nil, "", fmt.Errorf("project %d is not linked to %s", c.Project, c.Repo)
	}
	return nil, noStatus + "no open GitHub project is linked to " + c.Repo + "; " + setupHint, nil
}

// readIssue reads issue r, with its project items when p is not nil.
func (c *Client) readIssue(ctx context.Context, r tracker.Ref, p *project) (ghIssue, error) {
	var data struct {
		Repository struct {
			Issue *ghIssue `json:"issue"`
		} `json:"repository"`
	}
	n, err := number(r)
	if err != nil {
		return ghIssue{}, err
	}
	query, vars := issueQuery, []string{"-F", "number=" + strconv.Itoa(n)}
	if p != nil {
		query, vars = issueItemsQuery, append(vars, p.fieldVars()...)
	}
	err = c.graphQL(ctx, query, &data, vars...)
	if err != nil && !strings.Contains(err.Error(), "Could not resolve to an Issue") {
		return ghIssue{}, err
	}
	if data.Repository.Issue == nil {
		return ghIssue{}, fmt.Errorf("no issue %s in %s", r, c.Repo)
	}
	return *data.Repository.Issue, nil
}

// number is r's issue number; a Track key is not a GitHub issue.
func number(r tracker.Ref) (int, error) {
	n, ok := r.Number()
	if !ok {
		return 0, fmt.Errorf("%s is a Track key, and this repo keeps its issues on GitHub", r)
	}
	return n, nil
}

// Show implements tracker.Tracker.
func (c *Client) Show(ctx context.Context, r tracker.Ref) (tracker.Issue, string, error) {
	if _, err := number(r); err != nil {
		return tracker.Issue{}, "", err
	}
	p, warning, err := c.board(ctx)
	if err != nil {
		return tracker.Issue{}, "", err
	}
	g, err := c.readIssue(ctx, r, p)
	if err != nil {
		return tracker.Issue{}, "", err
	}
	i := c.issue(g)
	for _, it := range g.ProjectItems.Nodes {
		if p != nil && it.Project.ID == p.ID {
			it.apply(&i)
		}
	}
	for _, s := range g.SubIssues.Nodes {
		if s.State == "OPEN" && slices.ContainsFunc(s.ProjectItems.Nodes, func(it projectItem) bool {
			return p != nil && it.Project.ID == p.ID && it.finished()
		}) {
			i.Progress.Done++
		}
	}
	return i, warning, nil
}

type pageInfo struct {
	HasNextPage bool   `json:"hasNextPage"`
	EndCursor   string `json:"endCursor"`
}

// pages calls read with the cursor variables of each page, until the last.
func pages(read func(after []string) (pageInfo, error)) error {
	var after []string
	for {
		p, err := read(after)
		if err != nil || !p.HasNextPage {
			return err
		}
		after = []string{"-f", "after=" + p.EndCursor}
	}
}

// List implements tracker.Tracker: every open issue, newest first, joined with
// the project's items.
func (c *Client) List(ctx context.Context, label string) ([]tracker.Issue, string, error) {
	p, warning, err := c.board(ctx)
	if err != nil {
		return nil, "", err
	}
	out := []tracker.Issue{}
	subs := [][]subIssue{} // each of out's
	err = pages(func(after []string) (pageInfo, error) {
		var data struct {
			Repository struct {
				Issues struct {
					PageInfo pageInfo  `json:"pageInfo"`
					Nodes    []ghIssue `json:"nodes"`
				} `json:"issues"`
			} `json:"repository"`
		}
		err := c.graphQL(ctx, issuesQuery, &data, after...)
		for _, g := range data.Repository.Issues.Nodes {
			i := c.issue(g)
			if label == "" || slices.ContainsFunc(i.Labels, func(l string) bool { return strings.EqualFold(l, label) }) {
				out = append(out, i)
				subs = append(subs, g.SubIssues.Nodes)
			}
		}
		return data.Repository.Issues.PageInfo, err
	})
	if err != nil || p == nil {
		return out, warning, err
	}
	at := map[tracker.Ref]int{}
	for i, is := range out {
		at[is.Ref] = i
	}
	finished := map[string]bool{} // by issueKey, of any repo
	err = pages(func(after []string) (pageInfo, error) {
		var data struct {
			Repository struct {
				ProjectV2 struct {
					Items struct {
						PageInfo pageInfo `json:"pageInfo"`
						Nodes    []struct {
							Content struct {
								Number     int     `json:"number"`
								Repository repoRef `json:"repository"`
							} `json:"content"`
							values
						} `json:"nodes"`
					} `json:"items"`
				} `json:"projectV2"`
			} `json:"repository"`
		}
		vars := append(append([]string{"-F", "number=" + strconv.Itoa(p.Number)}, p.fieldVars()...), after...)
		err := c.graphQL(ctx, itemsQuery, &data, vars...)
		for _, n := range data.Repository.ProjectV2.Items.Nodes {
			if n.finished() {
				finished[issueKey(n.Content.Repository, n.Content.Number)] = true
			}
			if i, ok := at[ref(n.Content.Number)]; ok && c.here(n.Content.Repository) {
				n.apply(&out[i])
			}
		}
		return data.Repository.ProjectV2.Items.PageInfo, err
	})
	for i, of := range subs {
		for _, s := range of {
			if s.State == "OPEN" && finished[issueKey(s.Repository, s.Number)] {
				out[i].Progress.Done++
			}
		}
	}
	return out, warning, err
}

func issueKey(r repoRef, n int) string {
	return strings.ToLower(r.NameWithOwner) + "#" + strconv.Itoa(n)
}

// Closed is the issues closed since then, each with the status its closing gave
// it (done or wont_do).
func (c *Client) Closed(ctx context.Context, since time.Time) ([]tracker.Issue, error) {
	out := []tracker.Issue{}
	err := pages(func(after []string) (pageInfo, error) {
		var data struct {
			Repository struct {
				Issues struct {
					PageInfo pageInfo  `json:"pageInfo"`
					Nodes    []ghIssue `json:"nodes"`
				} `json:"issues"`
			} `json:"repository"`
		}
		vars := append([]string{"-f", "since=" + since.UTC().Format(time.RFC3339)}, after...)
		err := c.graphQL(ctx, closedQuery, &data, vars...)
		for _, g := range data.Repository.Issues.Nodes {
			// filterBy since goes by the last update, which can be long after the closing.
			if !g.ClosedAt.Before(since) {
				out = append(out, c.issue(g))
			}
		}
		return data.Repository.Issues.PageInfo, err
	})
	return out, err
}

// option is the id of f's option match accepts, "" for none.
func (f field) option(match func(string) bool) string {
	for _, o := range f.Options {
		if match(o.Name) {
			return o.ID
		}
	}
	return ""
}

func isStatus(s tracker.Status) func(string) bool {
	return func(name string) bool {
		got, ok := tracker.ParseStatus(name)
		return ok && got == s
	}
}

// write runs a mutation on project p. A token that may not is ErrNoBoard.
func (c *Client) write(ctx context.Context, p *project, query string, out any, vars ...string) error {
	args := []string{}
	for _, v := range append([]string{"project=" + p.ID}, vars...) {
		args = append(args, "-f", v)
	}
	err := c.graphQL(ctx, query, out, args...)
	if noScope(err) {
		return tracker.NoBoard(fmt.Errorf("the gh token lacks the project scope; %s: %w", setupHint, err))
	}
	return err
}

// add puts the issue with node id content on p and returns its item.
func (c *Client) add(ctx context.Context, p *project, content string) (string, error) {
	var data struct {
		Add struct {
			Item struct {
				ID string `json:"id"`
			} `json:"item"`
		} `json:"addProjectV2ItemById"`
	}
	err := c.write(ctx, p, addItem, &data, "content="+content)
	return data.Add.Item.ID, err
}

// writable is the project to write to, and ErrNoBoard when there is none.
func (c *Client) writable(ctx context.Context) (*project, error) {
	p, warning, err := c.board(ctx)
	if err == nil && p == nil {
		err = tracker.NoBoard(errors.New(strings.TrimPrefix(warning, noStatus)))
	}
	return p, err
}

// SetStatus implements tracker.Tracker.
func (c *Client) SetStatus(ctx context.Context, r tracker.Ref, s tracker.Status) error {
	return c.setField(ctx, r, "Status", isStatus(s), string(s))
}

// SetPriority implements tracker.Tracker.
func (c *Client) SetPriority(ctx context.Context, r tracker.Ref, p tracker.Priority) error {
	var match func(string) bool // nil clears the field
	if p != "" {
		match = func(name string) bool {
			got, ok := tracker.ParsePriority(name)
			return ok && got == p
		}
	}
	return c.setField(ctx, r, "Priority", match, string(p))
}

// setField sets r's project field name to the option match accepts, adding r to
// the project first when it is not on it. Nothing is written unless the project
// has the field and the option.
func (c *Client) setField(ctx context.Context, r tracker.Ref, name string, match func(string) bool, value string) error {
	if _, err := number(r); err != nil {
		return err
	}
	fail := func(err error) error {
		return fmt.Errorf("cannot set %s of #%s: %w", strings.ToLower(name), r, err)
	}
	p, err := c.writable(ctx)
	if errors.Is(err, tracker.ErrNoBoard) {
		return fail(err)
	} else if err != nil {
		return err
	}
	f := p.field(name)
	if f.ID == "" {
		return fail(tracker.NoBoard(fmt.Errorf("project %d has no %s field; %s", p.Number, name, setupHint)))
	}
	option := ""
	if match != nil {
		if option = f.option(match); option == "" {
			return fail(tracker.NoBoard(fmt.Errorf("the %s field has no option for %s; %s", name, value, setupHint)))
		}
	}
	g, err := c.readIssue(ctx, r, p)
	if err != nil {
		return err
	}
	item := g.item(p)
	if item == "" {
		if item, err = c.add(ctx, p, g.ID); err != nil {
			return fail(err)
		}
	}
	var ignored struct{}
	query, vars := clearItem, []string{"item=" + item, "field=" + f.ID}
	if match != nil {
		query, vars = setItem, append(vars, "option="+option)
	}
	if err := c.write(ctx, p, query, &ignored, vars...); err != nil {
		return fail(err)
	}
	return nil
}

// item is g's item on p, "" when g is not on it.
func (g ghIssue) item(p *project) string {
	for _, it := range g.ProjectItems.Nodes {
		if it.Project.ID == p.ID {
			return it.ID
		}
	}
	return ""
}

// AddMissing puts on the project each open issue updated since then (every one,
// for the zero time) that is not on it or has no status there, as
// setup-project.sh does: todo when it carries the ready label, else backlog. It
// returns those it gave a status.
func (c *Client) AddMissing(ctx context.Context, since time.Time) ([]tracker.Ref, error) {
	added := []tracker.Ref{}
	p, err := c.writable(ctx)
	if err != nil {
		return added, err
	}
	f := p.field("Status")
	todo, backlog := f.option(isStatus(tracker.Todo)), f.option(isStatus(tracker.Backlog))
	if todo == "" || backlog == "" {
		return added, tracker.NoBoard(fmt.Errorf("project %d has no Status field with Todo and Backlog; %s", p.Number, setupHint))
	}
	vars := []string{"-f", "status=" + f.Name}
	if !since.IsZero() {
		vars = append(vars, "-f", "since="+since.UTC().Format(time.RFC3339))
	}
	var missing []ghIssue
	err = pages(func(after []string) (pageInfo, error) {
		var data struct {
			Repository struct {
				Issues struct {
					PageInfo pageInfo  `json:"pageInfo"`
					Nodes    []ghIssue `json:"nodes"`
				} `json:"issues"`
			} `json:"repository"`
		}
		err := c.graphQL(ctx, missingQuery, &data, append(vars, after...)...)
		for _, g := range data.Repository.Issues.Nodes {
			if !slices.ContainsFunc(g.ProjectItems.Nodes, func(it projectItem) bool { return it.Project.ID == p.ID && it.Status != nil }) {
				missing = append(missing, g)
			}
		}
		return data.Repository.Issues.PageInfo, err
	})
	if err != nil {
		return added, err
	}
	for _, g := range missing {
		item := g.item(p)
		if item == "" {
			if item, err = c.add(ctx, p, g.ID); err != nil {
				return added, err
			}
		}
		option := backlog
		if slices.ContainsFunc(g.Labels.Nodes, func(l optionValue) bool { return strings.EqualFold(l.Name, c.ReadyLabel) }) {
			option = todo
		}
		var ignored struct{}
		if err := c.write(ctx, p, setItem, &ignored, "item="+item, "field="+f.ID, "option="+option); err != nil {
			return added, err
		}
		added = append(added, ref(g.Number))
	}
	return added, nil
}

// AddLabel implements tracker.Tracker.
func (c *Client) AddLabel(ctx context.Context, r tracker.Ref, label string) error {
	return c.editLabel(ctx, r, "--add-label", label)
}

// RemoveLabel implements tracker.Tracker.
func (c *Client) RemoveLabel(ctx context.Context, r tracker.Ref, label string) error {
	return c.editLabel(ctx, r, "--remove-label", label)
}

func (c *Client) editLabel(ctx context.Context, r tracker.Ref, flag, label string) error {
	if _, err := number(r); err != nil {
		return err
	}
	_, err := c.run(ctx, "issue", "edit", string(r), flag, label)
	return err
}
