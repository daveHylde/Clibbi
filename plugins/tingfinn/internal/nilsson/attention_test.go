package nilsson

import (
	"context"
	"os"
	"testing"
	"time"
)

// A herdr call that hangs under attention keeps its pipes open after attention
// itself is killed; the run must end all the same.
func TestAttentionEndsWhenAChildHangs(t *testing.T) {
	script := write(t, "attention", "#!/bin/sh\nsleep 20\necho '[]'\n")
	if err := os.Chmod(script, 0o755); err != nil {
		t.Fatal(err)
	}
	cx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	start := time.Now()
	if _, err := Attention(cx, script); err == nil {
		t.Error("a killed run gave no error")
	}
	if took := time.Since(start); took > 10*time.Second {
		t.Errorf("took %s", took)
	}
}
