package issue

// The behaviour every subcommand has, run against GitHub (a stand-in gh) and
// Track (a local server playing it): the same issues, the same expectations.

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/gh"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/track"
	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// ticket is an issue as both stand-ins have it.
type ticket struct {
	status, priority string
	labels           []string
	parent           int
	blockedBy        []int
}

func (t ticket) open() bool { return t.status != "done" && t.status != "wont_do" }

func world() map[int]ticket {
	return map[int]ticket{
		1: {status: "done", labels: []string{}},
		2: {status: "in_progress", priority: "high", labels: []string{}},
		3: {status: "wont_do", labels: []string{}},
		5: {status: "todo", priority: "critical", labels: []string{"bug"}, parent: 2, blockedBy: []int{1, 2}},
	}
}

// backend is one tracker holding world. writes is what was changed, as
// "<n> <field> <value>".
type backend struct {
	ref    func(n int) string
	open   Open
	writes func() []string
}

var backends = map[string]func(*testing.T, map[int]ticket) backend{"GitHub": github, "Track": onTrack}

var statusNames = map[string]string{"backlog": "Backlog", "todo": "Todo", "in_progress": "In progress",
	"review": "Review", "ready_deploy": "Ready to deploy", "done": "Done", "wont_do": "Won't do"}

type ghRunner func(args []string) (string, error)

func (r ghRunner) Run(_ context.Context, args ...string) ([]byte, error) {
	out, err := r(args)
	return []byte(out), err
}

func github(t *testing.T, issues map[int]ticket) backend {
	var writes []string
	var options []string
	for id, name := range statusNames {
		options = append(options, fmt.Sprintf(`{"id":%q,"name":%q}`, id, name))
	}
	board := `{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P","number":1,"fields":{"nodes":[` +
		`{"id":"FS","name":"Status","options":[` + strings.Join(options, ",") + `]},` +
		`{"id":"FP","name":"Priority","options":[{"id":"critical","name":"Critical"},{"id":"high","name":"High"},` +
		`{"id":"medium","name":"Medium"},{"id":"low","name":"Low"}]}]}}]}}}}`
	values := func(k ticket) string {
		v := `"status":{"name":"` + strings.ReplaceAll(statusNames[k.status], `"`, "") + `"}`
		if k.priority != "" {
			v += `,"priority":{"name":"` + k.priority + `"}`
		}
		return v
	}
	node := func(n int) string {
		k := issues[n]
		state, reason := "OPEN", ""
		if !k.open() {
			state = "CLOSED"
		}
		if k.status == "wont_do" {
			reason = "NOT_PLANNED"
		}
		var labels, blockers []string
		for _, l := range k.labels {
			labels = append(labels, `{"name":"`+l+`"}`)
		}
		for _, b := range k.blockedBy {
			s := "OPEN"
			if !issues[b].open() {
				s = "CLOSED"
			}
			blockers = append(blockers, fmt.Sprintf(`{"number":%d,"state":%q,"repository":{"nameWithOwner":"o/r"}}`, b, s))
		}
		parent := "null"
		if k.parent != 0 {
			parent = fmt.Sprintf(`{"number":%d,"repository":{"nameWithOwner":"o/r"}}`, k.parent)
		}
		return fmt.Sprintf(`{"id":"I%d","number":%d,"title":"T%d","url":"u","state":%q,"stateReason":%q,`+
			`"updatedAt":"2026-01-02T03:04:05Z","labels":{"nodes":[%s]},"parent":%s,"blockedBy":{"nodes":[%s]},`+
			`"projectItems":{"nodes":[{"id":"IT%d","project":{"id":"P"},%s}]}}`,
			n, n, n, state, reason, strings.Join(labels, ","), parent, strings.Join(blockers, ","), n, values(k))
	}
	arg := func(args []string, name string) string {
		for _, a := range args {
			if v, ok := strings.CutPrefix(a, name+"="); ok {
				return v
			}
		}
		return ""
	}
	run := ghRunner(func(args []string) (string, error) {
		call := strings.Join(args, " ")
		switch {
		case args[0] == "issue": // issue edit <n> --add-label <label>
			op := map[string]string{"--add-label": "+", "--remove-label": "-"}[args[3]]
			writes = append(writes, args[2]+" label "+op+args[4])
			return "", nil
		case strings.Contains(call, "updateProjectV2ItemFieldValue"), strings.Contains(call, "clearProjectV2ItemFieldValue"):
			field := map[string]string{"FS": "status", "FP": "priority"}[arg(args, "field")]
			writes = append(writes, strings.TrimPrefix(arg(args, "item"), "IT")+" "+field+" "+arg(args, "option"))
			return `{"data":{}}`, nil
		case strings.Contains(call, "projectsV2("):
			return board, nil
		case strings.Contains(call, "issue(number:$number)"):
			n, _ := strconv.Atoi(arg(args, "number"))
			if _, ok := issues[n]; !ok {
				return `{"data":{"repository":{"issue":null}}}`, nil
			}
			return `{"data":{"repository":{"issue":` + node(n) + `}}}`, nil
		}
		var nodes []string
		for _, n := range slices.Backward(slices.Sorted(maps.Keys(issues))) {
			if !issues[n].open() {
				continue
			}
			if strings.Contains(call, "projectV2(number") {
				nodes = append(nodes, fmt.Sprintf(`{"content":{"number":%d,"repository":{"nameWithOwner":"o/r"}},%s}`, n, values(issues[n])))
			} else {
				nodes = append(nodes, node(n))
			}
		}
		page := `{"pageInfo":{"hasNextPage":false},"nodes":[` + strings.Join(nodes, ",") + `]}`
		if strings.Contains(call, "projectV2(number") {
			return `{"data":{"repository":{"projectV2":{"items":` + page + `}}}}`, nil
		}
		return `{"data":{"repository":{"issues":` + page + `}}}`, nil
	})
	return backend{
		ref:    strconv.Itoa,
		open:   func(int) (tracker.Tracker, error) { return gh.New(run, "o/r"), nil },
		writes: func() []string { return writes },
	}
}

func onTrack(t *testing.T, issues map[int]ticket) backend {
	var mu sync.Mutex
	var writes []string
	key := func(n int) string { return "ABC-" + strconv.Itoa(n) }
	view := func(n int) map[string]any {
		k := issues[n]
		priority := k.priority
		if priority == "" {
			priority = "none"
		}
		v := map[string]any{"key": key(n), "title": fmt.Sprintf("T%d", n), "status": k.status, "priority": priority,
			"labels": k.labels, "parent": nil, "updated": "2026-01-02T03:04:05Z"}
		if k.parent != 0 {
			v["parent"] = key(k.parent)
		}
		return v
	}
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if r.Header.Get("Authorization") != "Bearer secret-token" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		rest, one := strings.CutPrefix(r.URL.Path, "/api/issues/")
		if !one {
			q := r.URL.Query()
			items := []any{}
			for _, n := range slices.Backward(slices.Sorted(maps.Keys(issues))) {
				label := q.Get("label")
				if q.Get("queue") == "ABC" && q.Get("open") == strconv.FormatBool(issues[n].open()) &&
					(label == "" || slices.Contains(issues[n].labels, label)) {
					items = append(items, view(n))
				}
			}
			reply(map[string]any{"items": items, "nextCursor": nil})
			return
		}
		n, _ := strconv.Atoi(strings.TrimPrefix(rest, "ABC-"))
		if _, ok := issues[n]; !ok {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		v := view(n)
		if r.Method == http.MethodPatch {
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			for field, value := range body {
				if field == "labels" {
					for _, l := range value.([]any) {
						if !slices.Contains(issues[n].labels, l.(string)) {
							writes = append(writes, fmt.Sprintf("%d label +%s", n, l))
						}
					}
					for _, l := range issues[n].labels {
						if !slices.Contains(value.([]any), any(l)) {
							writes = append(writes, fmt.Sprintf("%d label -%s", n, l))
						}
					}
					continue
				}
				writes = append(writes, fmt.Sprintf("%d %s %v", n, field, value))
			}
			reply(map[string]any{"result": v, "appliedRules": []any{}, "dryRun": false})
			return
		}
		links := []any{}
		for _, b := range issues[n].blockedBy {
			links = append(links, map[string]any{"type": "blocks", "direction": "in", "key": key(b), "status": issues[b].status})
		}
		// Neither of these blocks this issue.
		links = append(links, map[string]any{"type": "blocks", "direction": "out", "key": "ABC-90", "status": "todo"},
			map[string]any{"type": "relates", "direction": "out", "key": "ABC-91", "status": "todo"})
		v["links"] = links
		reply(v)
	}))
	t.Cleanup(server.Close)
	root, store := checkout(t, server, "secret-token")
	return backend{
		ref: key,
		open: func(int) (tracker.Tracker, error) {
			tr, _, err := track.Open(root, store, server.Client().Transport)
			return tr, err
		},
		writes: func() []string { return writes },
	}
}

// checkout is a repo whose tracker doc names queue ABC on server, and a token
// store holding token for it ("" for none).
func checkout(t *testing.T, server *httptest.Server, token string) (string, track.Store) {
	t.Helper()
	root, store := t.TempDir(), track.Store{Dir: t.TempDir()}
	doc := filepath.Join(root, "docs", "agents", "issue-tracker.md")
	if err := os.MkdirAll(filepath.Dir(doc), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(doc, []byte("Issues live on "+server.URL+"/board/ABC.\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if token != "" {
		if err := store.Save(strings.TrimPrefix(server.URL, "https://"), track.Token{Value: token}); err != nil {
			t.Fatal(err)
		}
	}
	return root, store
}

func each(t *testing.T, test func(t *testing.T, b backend, run func(args ...string) (int, map[string]any, string))) {
	for name, make := range backends {
		t.Run(name, func(t *testing.T) {
			b := make(t, world())
			test(t, b, func(args ...string) (int, map[string]any, string) {
				var out, errs strings.Builder
				code := Run(context.Background(), args, b.open, io.Writer(&out), &errs)
				var v map[string]any
				if code == 0 {
					if err := json.Unmarshal([]byte(out.String()), &v); err != nil {
						t.Fatal(err)
					}
				}
				return code, v, errs.String()
			})
		})
	}
}

// fields is what both trackers say alike about an issue.
func fields(b backend, n int, v map[string]any) string {
	k := world()[n]
	blockers, labels := []any{}, []any{}
	for _, x := range k.blockedBy {
		if world()[x].open() {
			blockers = append(blockers, b.ref(x))
		}
	}
	for _, l := range k.labels {
		labels = append(labels, l)
	}
	parent := ""
	if k.parent != 0 {
		parent = b.ref(k.parent)
	}
	want := map[string]any{"ref": b.ref(n), "title": fmt.Sprintf("T%d", n), "open": k.open(), "status": k.status,
		"priority": k.priority, "labels": labels, "parent": parent, "blockers": blockers, "updated": "2026-01-02T03:04:05Z"}
	for name, w := range want {
		got := v[name]
		if list, ok := w.([]any); ok && len(list) == 0 && got == nil {
			continue
		}
		if !reflect.DeepEqual(got, w) {
			return fmt.Sprintf("#%d %s = %#v, want %#v", n, name, got, w)
		}
	}
	return ""
}

func TestShowOnEveryTracker(t *testing.T) {
	each(t, func(t *testing.T, b backend, run func(...string) (int, map[string]any, string)) {
		for n := range world() {
			code, v, errs := run("show", b.ref(n))
			if code != 0 {
				t.Fatalf("show %d: %s", n, errs)
			}
			if diff := fields(b, n, v); diff != "" {
				t.Error(diff)
			}
			if u, _ := v["url"].(string); u == "" {
				t.Errorf("#%d has no url", n)
			}
		}
		if code, _, errs := run("show", b.ref(77)); code != 1 || !strings.Contains(errs, "no issue "+b.ref(77)) {
			t.Errorf("show of a missing issue: %d %q", code, errs)
		}
	})
}

func TestListOnEveryTracker(t *testing.T) {
	each(t, func(t *testing.T, b backend, run func(...string) (int, map[string]any, string)) {
		for label, want := range map[string][]int{"": {5, 2}, "bug": {5}, "absent": {}} {
			code, v, errs := run("list", "--label", label)
			if code != 0 {
				t.Fatalf("list %q: %s", label, errs)
			}
			issues := v["issues"].([]any)
			if len(issues) != len(want) {
				t.Fatalf("list %q = %v, want %v", label, issues, want)
			}
			for i, n := range want {
				if diff := fields(b, n, issues[i].(map[string]any)); diff != "" {
					t.Error(diff)
				}
			}
		}
	})
}

func TestWritesOnEveryTracker(t *testing.T) {
	for _, c := range []struct {
		name    string
		n       int
		args    []string // the ref goes after the command
		writes  []string
		changed bool
		status  any
	}{
		{"status", 5, []string{"status", "review"}, []string{"5 status review"}, true, "review"},
		{"status backward", 2, []string{"status", "todo"}, []string{"2 status todo"}, true, "todo"},
		{"forward", 5, []string{"status", "in_progress", "--forward"}, []string{"5 status in_progress"}, true, "in_progress"},
		{"forward never goes back", 2, []string{"status", "todo", "--forward"}, nil, false, "in_progress"},
		{"forward leaves done", 1, []string{"status", "review", "--forward"}, nil, false, "done"},
		{"forward leaves wont_do", 3, []string{"status", "done", "--forward"}, nil, false, "wont_do"},
		{"priority", 5, []string{"priority", "low"}, []string{"5 priority low"}, true, nil},
		{"add label", 5, []string{"label", "--add", "ui"}, []string{"5 label +ui"}, true, nil},
		{"remove label", 5, []string{"label", "--remove", "bug"}, []string{"5 label -bug"}, true, nil},
	} {
		t.Run(c.name, func(t *testing.T) {
			each(t, func(t *testing.T, b backend, run func(...string) (int, map[string]any, string)) {
				code, v, errs := run(append([]string{c.args[0], b.ref(c.n)}, c.args[1:]...)...)
				if code != 0 {
					t.Fatal(errs)
				}
				if got := b.writes(); !slices.Equal(got, c.writes) {
					t.Errorf("writes = %q, want %q", got, c.writes)
				}
				if v["ref"] != b.ref(c.n) || v["changed"] != c.changed || v["status"] != c.status {
					t.Errorf("printed %v", v)
				}
			})
		})
	}
}

// Only GitHub's projects can unset a priority; Track's issues always have one of
// the four or what they were made with.
func TestPriorityNoneIsRefusedOnTrack(t *testing.T) {
	b := onTrack(t, world())
	var out, errs strings.Builder
	code := Run(context.Background(), []string{"priority", b.ref(5), "none"}, b.open, &out, &errs)
	if code != 1 || !strings.Contains(errs.String(), "Track has no priority none") || !strings.Contains(errs.String(), "critical, high, medium or low") {
		t.Errorf("%d %q", code, errs.String())
	}
	if w := b.writes(); len(w) != 0 {
		t.Errorf("written: %v", w)
	}
}
