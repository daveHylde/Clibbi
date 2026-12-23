package gh

import (
	"context"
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
