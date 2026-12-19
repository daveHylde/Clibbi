package nilsson

import (
	"errors"
	"fmt"
	"io/fs"
	"math/rand/v2"
	"os"
	"path/filepath"
	"time"
)

// MailRoot is where herr-nilsson's inboxes live, the same folder pb's
// skills/herr-nilsson/mail.sh uses: one mailbox per agent name, with `pane`
// (its reader), tmp/, new/ and cur/.
func MailRoot() string {
	base := os.Getenv("XDG_STATE_HOME")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, ".local", "state")
	}
	return filepath.Join(base, "herr-nilsson", "mail")
}

// Send puts text in name's inbox when name has claimed one, so it never types
// into that agent's input field. delivered is false when there is no inbox:
// send it another way then.
func Send(name, text string) (delivered bool, err error) {
	box := filepath.Join(MailRoot(), name)
	if _, err := os.Stat(filepath.Join(box, "pane")); err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return false, nil
		}
		return false, err
	}
	for _, d := range []string{"tmp", "new", "cur"} {
		if err := os.MkdirAll(filepath.Join(box, d), 0o755); err != nil {
			return false, err
		}
	}
	f := fmt.Sprintf("%d.%d.%d.msg", time.Now().UnixNano(), os.Getpid(), rand.IntN(32768))
	tmp := filepath.Join(box, "tmp", f)
	if err := os.WriteFile(tmp, []byte(text), 0o644); err != nil {
		return false, err
	}
	if err := os.Rename(tmp, filepath.Join(box, "new", f)); err != nil {
		os.Remove(tmp)
		return false, err
	}
	return true, nil
}
