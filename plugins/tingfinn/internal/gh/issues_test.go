package gh

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/daveHylde/Clibbi/plugins/tingfinn/internal/tracker"
)

// Closed is what closed since then; a later touch of an older one does not count.
func TestClosed(t *testing.T) {
	f := &fake{out: `{"data":{"repository":{"issues":{"nodes":[` +
		`{"number":1,"state":"CLOSED","stateReason":"COMPLETED","closedAt":"2026-12-20T10:00:00Z"},` +
		`{"number":2,"state":"CLOSED","stateReason":"NOT_PLANNED","closedAt":"2026-12-21T10:00:00Z"},` +
		`{"number":3,"state":"CLOSED","stateReason":"COMPLETED","closedAt":"2026-10-01T10:00:00Z"}]}}}}`}
	got, err := New(f, "o/r").Closed(context.Background(), time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC))
	if err != nil || len(got) != 2 || got[0].Status != tracker.Done || got[1].Status != tracker.WontDo {
		t.Errorf("Closed = %+v, %v", got, err)
	}
	if !strings.Contains(f.calls[0], "-f since=2026-12-01T00:00:00Z") {
		t.Errorf("since not sent: %s", f.calls[0])
	}
}

// replies answers each gh call with the first reply whose key is in it.
type replies [][2]string

func (r replies) Run(_ context.Context, args ...string) ([]byte, error) {
	call := strings.Join(args, " ")
	for _, a := range r {
		if strings.Contains(call, a[0]) {
			return []byte(a[1]), nil
		}
	}
	return nil, errors.New("unexpected call: " + call)
}

// #146: a sub-issue is finished when closed, or when the project calls it done
// or won't do.
func TestProgressCountsAnOpenSubIssueTheProjectCallsFinished(t *testing.T) {
	board := `{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P","number":1}]}}}}`
	item := func(n int, repo, status string) string {
		return fmt.Sprintf(`{"content":{"number":%d,"repository":{"nameWithOwner":%q}},"status":{"name":%q}}`, n, repo, status)
	}
	// #2 is done, #3 won't do, #4 closed, #5 in review; o/x#5 is done, o/y#2 is not.
	sub := func(n int, repo, state, project, status string) string {
		return fmt.Sprintf(`{"number":%d,"state":%q,"repository":{"nameWithOwner":%q},"projectItems":{"nodes":[{"project":{"id":%q},"status":{"name":%q}}]}}`,
			n, state, repo, project, status)
	}
	issue := `{"number":1,"state":"OPEN","subIssues":{"nodes":[` + strings.Join([]string{
		sub(2, "o/r", "OPEN", "P", "Done"), sub(3, "o/r", "OPEN", "P", "Won't do"), sub(4, "o/r", "CLOSED", "P", "Done"),
		sub(5, "o/r", "OPEN", "P", "Review"), sub(5, "o/x", "OPEN", "P", "Done"), sub(2, "o/y", "OPEN", "other", "Done"),
	}, ",") + `]}}`
	c := New(replies{
		{"projectsV2(first", board},
		{"issues(first", `{"data":{"repository":{"issues":{"nodes":[` + issue + `]}}}}`},
		{"projectV2(number", `{"data":{"repository":{"projectV2":{"items":{"nodes":[` + strings.Join([]string{
			item(2, "o/r", "Done"), item(3, "o/r", "Won't do"), item(5, "o/r", "Review"), item(5, "o/x", "Done"), item(2, "o/y", "Todo"),
		}, ",") + `]}}}}}`},
		{"issue(number", `{"data":{"repository":{"issue":` + issue + `}}}`},
	}, "o/r")
	want := tracker.Progress{Done: 4, Total: 6}
	list, _, err := c.List(context.Background(), "")
	if err != nil || len(list) != 1 || list[0].Progress != want {
		t.Errorf("List = %+v, %v, want progress %+v", list, err, want)
	}
	shown, _, err := c.Show(context.Background(), "1")
	if err != nil || shown.Progress != want {
		t.Errorf("Show progress = %+v, %v, want %+v", shown.Progress, err, want)
	}
}
