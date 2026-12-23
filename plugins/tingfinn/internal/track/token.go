package track

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// command is what errors name to save a token.
const command = "`tingfinn token`"

// Token is a personal token as it is stored.
type Token struct {
	Value   string    `json:"token"`
	Expires time.Time `json:"expires"`
}

// Store keeps one token per host, each in a file only the user can read,
// under Dir.
type Store struct{ Dir string }

// DefaultStore is the store under the user's config folder.
func DefaultStore() (Store, error) {
	dir, err := os.UserConfigDir()
	return Store{Dir: filepath.Join(dir, "tingfinn")}, err
}

func (s Store) path(host string) string { return filepath.Join(s.Dir, "tokens", host+".json") }

// Load is the token saved for host, and no other.
func (s Store) Load(host string) (Token, error) {
	var t Token
	b, err := os.ReadFile(s.path(host))
	if errors.Is(err, fs.ErrNotExist) {
		return t, fmt.Errorf("no Track token for %s; run %s in the repo's checkout", host, command)
	}
	if err != nil {
		return t, err
	}
	// The decoder's error could quote the file, and so the token.
	if json.Unmarshal(b, &t) != nil || !wellFormed(t.Value) {
		return Token{}, fmt.Errorf("cannot read the Track token for %s; run %s to save it again", host, command)
	}
	return t, nil
}

// Save stores t for host with mode 600.
func (s Store) Save(host string, t Token) error {
	b, err := json.Marshal(t)
	if err != nil {
		return err
	}
	path := s.path(host)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(path), ".token-*") // mode 600
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(b)
	if err := errors.Join(err, f.Chmod(0o600), f.Close()); err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

// wellFormed reports whether s can be a token: printable ASCII, no spaces.
func wellFormed(s string) bool {
	return s != "" && !strings.ContainsFunc(s, func(r rune) bool { return r <= ' ' || r > '~' })
}

// Login is `tingfinn token`: it asks for the token of Board's host, checks it
// against Track and saves it.
type Login struct {
	Board     Board
	Store     Store
	Transport http.RoundTripper // nil for the default
	// Ask prompts the user for a line; hidden keeps what is typed off screen.
	Ask func(prompt string, hidden bool) (string, error)
	Out io.Writer
	Now time.Time
}

// maxLife is Track's longest token life, and a day of slack for time zones.
const maxLife = 91 * 24 * time.Hour

// Run asks, checks and saves.
func (l Login) Run(ctx context.Context) error {
	host := l.Board.Host
	value, err := l.Ask("Personal token for https://"+host+" (create it on Track's token page): ", true)
	if err != nil {
		return err
	}
	value = strings.TrimSpace(value)
	if !wellFormed(value) {
		return errors.New("that is not a token; nothing saved")
	}
	c := New(l.Board, value, l.Transport)
	var me struct {
		Email, Name string
	}
	if err := c.call(ctx, http.MethodGet, "/auth/me", nil, nil, &me); err != nil {
		return err
	}
	who := me.Email
	if who == "" {
		who = me.Name
	}
	if who == "" {
		return fmt.Errorf("Track at %s does not know that token; nothing saved", host)
	}
	expires, ok := c.expiry(ctx)
	if !ok {
		day, err := l.Ask("Track did not say when it expires. Expiry date (YYYY-MM-DD): ", false)
		if err != nil {
			return err
		}
		// The input is never quoted back: it could be the token, pasted twice.
		expires, err = time.Parse(time.DateOnly, strings.TrimSpace(day))
		if err != nil || expires.Before(l.Now.Truncate(24*time.Hour)) || expires.After(l.Now.Add(maxLife)) {
			return errors.New("the expiry must be a date from today to 90 days ahead, as YYYY-MM-DD; nothing saved")
		}
	}
	if err := l.Store.Save(host, Token{Value: value, Expires: expires}); err != nil {
		return err
	}
	_, err = fmt.Fprintf(l.Out, "Saved the token of %s for %s; it expires %s.\n", c.redact(who), host, expires.Format(time.DateOnly))
	return err
}

// expiry is when c's own token expires, from Track's token list; false when
// Track does not let the token read the list or does not point it out.
func (c *Client) expiry(ctx context.Context) (time.Time, bool) {
	var tokens []struct {
		Prefix    string
		ExpiresAt time.Time
	}
	if c.call(ctx, http.MethodGet, "/api/tokens", nil, nil, &tokens) != nil {
		return time.Time{}, false
	}
	var found []time.Time
	for _, t := range tokens {
		if p := strings.TrimRight(t.Prefix, ".…*"); p != "" && strings.HasPrefix(c.token, p) && !t.ExpiresAt.IsZero() {
			found = append(found, t.ExpiresAt)
		}
	}
	if len(found) != 1 {
		return time.Time{}, false
	}
	return found[0], true
}
