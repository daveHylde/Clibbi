package nilsson

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSendWithoutInboxIsNotDelivered(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	ok, err := Send("herr-nilsson-r", "hi")
	if ok || err != nil {
		t.Fatalf("Send = %v, %v; want false, nil", ok, err)
	}
}

func TestSendLandsInAClaimedInbox(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("XDG_STATE_HOME", dir)
	box := filepath.Join(dir, "herr-nilsson", "mail", "herr-nilsson-r")
	if err := os.MkdirAll(box, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(box, "pane"), []byte("w1:p1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	ok, err := Send("herr-nilsson-r", "user: enqueue #43")
	if !ok || err != nil {
		t.Fatalf("Send = %v, %v; want true, nil", ok, err)
	}
	got, _ := filepath.Glob(filepath.Join(box, "new", "*.msg"))
	if len(got) != 1 {
		t.Fatalf("new/ holds %v, want one message", got)
	}
	if b, _ := os.ReadFile(got[0]); string(b) != "user: enqueue #43" {
		t.Errorf("message = %q", b)
	}
	if left, _ := os.ReadDir(filepath.Join(box, "tmp")); len(left) != 0 {
		t.Errorf("tmp/ not emptied: %v", left)
	}
}

func TestMailRootDefaultsUnderHome(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", "")
	t.Setenv("HOME", "/h")
	if got := MailRoot(); got != "/h/.local/state/herr-nilsson/mail" {
		t.Errorf("MailRoot = %q", got)
	}
}
