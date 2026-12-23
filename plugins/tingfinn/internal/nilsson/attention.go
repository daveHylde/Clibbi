package nilsson

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// Session is one Claude session that waits for the user, as `attention --json`
// (pb's) lists it; the rules for who waits are its own.
type Session struct {
	Name      string `json:"name"` // agent name, else "<workspace> / <tab>"
	Workspace string `json:"workspace"`
	Tab       string `json:"tab"` // herdr tab id
	Pane      string `json:"pane"`
	Since     int64  `json:"since"` // Unix seconds
	Kind      string `json:"kind"`  // question, permission, declared, queue, ended, broken off
	About     string `json:"about"` // one line
}

// Attention runs the attention at script and returns who it lists.
func Attention(ctx context.Context, script string) ([]Session, error) {
	var out, errb bytes.Buffer
	cmd := exec.CommandContext(ctx, script, "--json")
	cmd.Stdout, cmd.Stderr = &out, &errb
	// A herdr call it started can outlive it and hold the pipes open.
	cmd.WaitDelay = 2 * time.Second
	if err := cmd.Run(); err != nil {
		if msg := strings.TrimSpace(errb.String()); msg != "" {
			return nil, fmt.Errorf("%w: %s", err, msg)
		}
		return nil, err
	}
	var s []Session
	if err := json.Unmarshal(out.Bytes(), &s); err != nil {
		return nil, fmt.Errorf("parse: %w", err)
	}
	return s, nil
}
