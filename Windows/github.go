package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"time"
)

// Only the official main branch is trusted. The manifest cannot supply URLs.
// This is separate from signed folder subscriptions and executable updates.
const githubRoot = "https://raw.githubusercontent.com/SimonLhoest/EmoteSwap/main/Library/"
const githubID = "51CAF249-CCFB-4218-BC81-559004A407EF"

var githubFile = regexp.MustCompile(`^emojis/[a-zA-Z0-9_-]{1,70}\.webp$`)
var githubError = errors.New("GitHub update unavailable or invalid. Keeping the last library. Retry with Refresh.")
var githubHTTP = &http.Client{Timeout: 25 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

type githubEntry struct {
	Slot, Alias, File, SHA256 string
	Frames                    int
}
type githubCatalog struct {
	Version, Generation int
	Emotes              []githubEntry
}

func fetchGitHub(ctx context.Context, path string, limit int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, "GET", githubRoot+path, nil)
	if err != nil {
		return nil, err
	}
	resp, err := githubHTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 || resp.ContentLength > limit {
		return nil, githubError
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil || len(b) == 0 || int64(len(b)) > limit {
		return nil, githubError
	}
	return b, nil
}

// Build the complete next view before changing the active connection. Only
// hash-addressed blobs are shared across generations, including offline restarts.
func githubLibrary(raw []byte, prior Pin, cache string, fetch func(string) ([]byte, error)) (*Library, error) {
	var doc githubCatalog
	if len(raw) > 1000000 || json.Unmarshal(raw, &doc) != nil || doc.Version != 1 || doc.Generation < 1 || doc.Generation > 999999999 || len(doc.Emotes) > len(catalog) {
		return nil, githubError
	}
	h := sha(raw)
	if prior.Generation > doc.Generation || (prior.Generation == doc.Generation && prior.Hash != h) {
		return nil, githubError
	}
	l := &Library{Approved: Approved{Library: githubID, Generation: doc.Generation, Slots: map[string]Ref{}}, Hash: h, Images: map[string]*Record{}}
	aliases := map[string]bool{}
	for _, v := range doc.Emotes {
		if !slotOK(v.Slot) || !goodName.MatchString(v.Alias) || !goodHash.MatchString(v.SHA256) || !githubFile.MatchString(v.File) || v.Frames < 1 || v.Frames > 300 || aliases[v.Alias] || l.Slots[v.Slot].Number != 0 {
			return nil, githubError
		}
		aliases[v.Alias] = true
		l.Slots[v.Slot] = Ref{doc.Generation, v.SHA256}
	}
	if err := os.MkdirAll(cache, 0700); err != nil {
		return nil, err
	}
	root, err := directory(cache)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	total := 0
	for _, v := range doc.Emotes {
		b, err := safeRead(root, v.SHA256, 16000000)
		missing := err != nil || sha(b) != v.SHA256
		if missing {
			if fetch == nil {
				return nil, githubError
			}
			b, err = fetch(v.File)
			if err != nil || len(b) > 16000000 || sha(b) != v.SHA256 {
				return nil, githubError
			}
		}
		total += len(b)
		if total > 128000000 || len(b) < 12 || !bytes.Equal(b[:4], []byte("RIFF")) || string(b[8:12]) != "WEBP" {
			return nil, githubError
		}
		movie, err := importMovie(b)
		if err != nil || len(movie.Frames) != v.Frames {
			return nil, githubError
		}
		if missing {
			if err = atomicFile(filepath.Join(cache, v.SHA256), b); err != nil {
				return nil, err
			}
		}
		l.Images[v.Slot] = &Record{Library: githubID, Slot: v.Slot, Alias: v.Alias, Animate: v.Frames > 1, webp: b}
	}
	return l, nil
}

func (c *client) githubDir() string { return filepath.Join(c.home, "GitHub") }
func (c *client) savedGitHub() (*Library, error) {
	root, e := directory(c.githubDir())
	if e != nil {
		return nil, e
	}
	defer root.Close()
	b, e := safeRead(root, c.conf.Trust.Hash+".json", 1000000)
	if e != nil || sha(b) != c.conf.Trust.Hash {
		return nil, githubError
	}
	return githubLibrary(b, c.conf.Trust, c.githubDir(), nil)
}

func (c *client) githubSync() error {
	c.nextGitHub = time.Now().Add(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	raw, e := fetchGitHub(ctx, "manifest.json", 1000000)
	if e != nil {
		return githubError
	}
	var pin Pin
	if c.conf.GitHub {
		pin = c.conf.Trust
		if c.live != nil && sha(raw) == pin.Hash {
			c.online = true
			c.problem = ""
			return nil
		}
	}
	l, e := githubLibrary(raw, pin, c.githubDir(), func(p string) ([]byte, error) { return fetchGitHub(ctx, p, 16000000) })
	if e != nil {
		return githubError
	}
	if e = atomicFile(filepath.Join(c.githubDir(), l.Hash+".json"), raw); e != nil {
		return githubError
	}
	switching := !c.conf.GitHub
	next := configuration{GitHub: true, Trust: l.pin(), Auto: c.conf.Auto, Layout: c.conf.Layout}
	if e = c.save(next); e != nil {
		return e
	}
	c.live = l
	c.online = true
	c.canSuggest = false
	// Refresh the update channel on connection. Later artwork edits do
	// not invalidate an already verified installer for this same source.
	if switching {
		c.update = nil
		c.nextReleaseCheck = time.Time{}
	}
	c.draft = nil
	c.queued = next.Auto
	c.latest = nil
	c.scanned = ""
	c.problem = ""
	c.inboxNote = ""
	c.notice = fmt.Sprintf("GitHub · %d emoji ready.", len(l.Images))
	return nil
}
