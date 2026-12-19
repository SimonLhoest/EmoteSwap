package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type configuration struct {
	GitHub          bool
	Version         int
	Approved, Inbox string
	Trust           Pin
	Auto            bool
	Layout          string
	// This is a last successful check, never proof of current on-disk contents.
	VerifiedHash     string
	VerifiedRenderer int
}
type command struct {
	Token, Action, Code, Kind, Slot, Dest, Alias, Release, Image string
	Animate, Enabled                                             bool
	Slots                                                        []string
	folder                                                       string // Populated only by the Windows folder picker.
}
type tile struct {
	Slot, Alias string
	Moving      bool
}
type state struct {
	PendingInstall, PreviouslyVerified                               bool
	GitHub                                                           bool
	AppUpdate                                                        string
	Approved, Inbox, Publisher, Revision, Notice, Problem, InboxNote string
	Signed, Ready, Stopped, Auto, CanAuto                            bool
	Items                                                            []tile
	Result                                                           *report
}
type event struct {
	Type     string
	View     *state            `json:",omitempty"`
	Text     string            `json:",omitempty"`
	Bad      bool              `json:",omitempty"`
	Images   map[string]string `json:",omitempty"`
	Revision string            `json:",omitempty"`
}
type client struct {
	nextReleaseCheck                                time.Time
	releases                                        chan releaseResult
	checkingRelease                                 bool
	nextGitHub                                      time.Time
	update                                          *appRelease
	home, local                                     string
	conf                                            configuration
	live                                            *Library
	online, canSuggest, stopped, wasStopped, queued bool
	problem, inboxNote, notice                      string
	latest                                          *report
	scanned                                         string
	draft                                           *Record
	send                                            func(event)
	stoppedNow                                      func() bool
}

func (c *client) save(next configuration) error {
	next.Version = 1
	b, e := json.Marshal(next)
	if e != nil {
		return e
	}
	if e = atomicFile(filepath.Join(c.home, "connection.json"), b); e != nil {
		return errors.New("Could not save the connection on this PC.")
	}
	c.conf = next
	return nil
}
func (c *client) savedSet(id string) string { return filepath.Join(c.home, "Approved", id) }
func (c *client) start() error {
	if e := os.MkdirAll(c.home, 0700); e != nil || !privateDir(c.home) {
		return errors.New("Could not open the local settings folder.")
	}
	root, e := directory(c.home)
	if e != nil {
		return e
	}
	defer root.Close()
	c.stopped = c.stoppedNow()
	c.wasStopped = c.stopped
	if _, e = root.Lstat("connection.json"); os.IsNotExist(e) {
		return nil
	}
	raw, e := safeRead(root, "connection.json", 65536)
	var cfg configuration
	if e != nil || json.Unmarshal(raw, &cfg) != nil || cfg.Version != 1 {
		return errors.New("Unreadable local settings. Reconnect using your publisher code.")
	}
	if cfg.GitHub {
		if cfg.Trust.Library != githubID || !goodHash.MatchString(cfg.Trust.Hash) || cfg.Approved != "" || cfg.Inbox != "" {
			return githubError
		}
		c.conf = cfg
		c.live, _ = c.savedGitHub()
		c.queued = cfg.Auto && (c.stopped || !c.verifiedBefore())
		return nil
	}
	if cfg.Approved == "" {
		return nil
	}
	if !goodUUID.MatchString(cfg.Trust.Library) || !goodHash.MatchString(cfg.Trust.Hash) || len(cfg.Trust.Signer) != 32 || !filepath.IsAbs(cfg.Approved) {
		return invalidRelease
	}
	c.conf = cfg
	c.live, _ = loadLibrary(c.savedSet(cfg.Trust.Library), cfg.Trust, nil, "")
	c.queued = cfg.Auto
	return nil
}
func (c *client) verifiedBefore() bool {
	return c.conf.GitHub && c.live != nil && c.conf.VerifiedRenderer == rendererVersion && c.conf.VerifiedHash == c.live.Hash
}
func (c *client) publishView() {
	v := state{PendingInstall: c.queued, Stopped: c.stopped, Problem: c.problem, Notice: c.notice, InboxNote: c.inboxNote, Auto: c.conf.Auto, CanAuto: c.conf.GitHub || c.conf.Layout != "", Ready: c.canSuggest, Signed: c.online, Result: c.latest, Items: []tile{}}
	if c.conf.GitHub {
		v.GitHub = true
		v.PreviouslyVerified = c.verifiedBefore() && !c.stopped && !c.queued && c.latest == nil
		v.Approved = "GitHub · SimonLhoest/EmoteSwap"
	}
	if c.conf.Approved != "" {
		v.Approved = filepath.Base(c.conf.Approved)
		v.Publisher = code(c.conf.Trust.Signer)
		if c.conf.Inbox != "" {
			v.Inbox = filepath.Base(c.conf.Inbox)
		}
	}
	if c.live != nil {
		v.Revision = c.live.Hash
		for _, k := range ordered {
			if r := c.live.Images[k]; r != nil {
				v.Items = append(v.Items, tile{k, r.Alias, r.Animate && (len(r.webp) > 0 || bytes.Contains(r.image(), []byte("acTL")))})
			}
		}
	}
	if c.online && c.update != nil {
		v.AppUpdate = c.update.tag
	}
	c.send(event{Type: "state", View: &v})
}
func (c *client) connect(path, provided string) error {
	if c.conf.GitHub {
		return errors.New("Disconnect GitHub before choosing a folder.")
	}
	if path == "" {
		return nil
	}
	normalized := strings.ToUpper(strings.Join(strings.Fields(strings.ReplaceAll(provided, "-", "")), ""))
	d, e := directory(path)
	if e != nil {
		return e
	}
	next, _, e := getHeader(d)
	d.Close()
	if e != nil {
		return e
	}
	if normalized != strings.ReplaceAll(code(next.Signer), "-", "") {
		return errors.New("Publisher code mismatch. Ask the publisher for the code from Manage, then Copy code.")
	}
	if c.conf.Approved != "" && !c.conf.Trust.accept(next) {
		return errors.New("Different publisher or earlier release. Keep the existing connection or restore and disconnect first.")
	}
	if !separate(path, c.home) {
		return errors.New("Choose the synced library outside EmoteSwap’s local data folder.")
	}
	if c.conf.Inbox != "" && !separate(c.conf.Inbox, path) {
		return wrongInbox
	}
	l, e := loadLibrary(path, next.pin(), nil, c.savedSet(next.Library))
	if e != nil {
		return e
	}
	conf := c.conf
	conf.Approved = path
	conf.Trust = l.pin()
	if e = c.save(conf); e != nil {
		return e
	}
	c.live = l
	c.latest = nil
	c.online = true
	c.scanned = ""
	c.problem = ""
	c.notice = fmt.Sprintf("Verified %d emoji. Scan Teams to check your PC.", len(l.Images))
	c.checkInbox()
	return nil
}
func (c *client) checkInbox() {
	c.canSuggest = false
	c.inboxNote = ""
	if c.conf.Inbox == "" || c.live == nil {
		return
	}
	d, e := openInbox(c.conf.Approved, c.conf.Inbox, c.live)
	if e != nil {
		c.inboxNote = e.Error()
		return
	}
	d.Close()
	c.canSuggest = c.online
}
func (c *client) sync() error {
	if c.conf.GitHub {
		if time.Now().Before(c.nextGitHub) {
			if c.online {
				return nil
			}
			return githubError
		}
		if err := c.githubSync(); err != nil {
			c.online = false
			c.problem = githubError.Error()
			return err
		}
		return nil
	}
	if c.conf.Approved == "" {
		return nil
	}
	l, e := loadLibrary(c.conf.Approved, c.conf.Trust, c.live, c.savedSet(c.conf.Trust.Library))
	if e != nil {
		c.online = false
		c.canSuggest = false
		c.problem = "Approved sync paused. " + userError(e)
		return e
	}
	if c.live == nil || l.Hash != c.live.Hash {
		next := c.conf
		next.Trust = l.pin()
		if e = c.save(next); e != nil {
			c.online = false
			c.problem = e.Error()
			return e
		}
		c.live = l
		c.latest = nil
		c.scanned = ""
		c.queued = c.conf.Auto
		c.notice = fmt.Sprintf("Updated to %d approved emoji.", len(l.Images))
	}
	c.online = true
	c.problem = ""
	c.checkInbox()
	return nil
}

// Before joining any shared workspace, a tester can examine the first
// twenty standard travel emoji. This check never creates a cache file.
func (c *client) preflight() error {
	if !c.stoppedNow() {
		return errClose
	}
	c.scanned = ""
	c.latest = nil
	c.notice = ""
	dir, e := locateCache(c.local)
	if e != nil {
		return e
	}
	root, e := directory(dir)
	if e != nil {
		return errLayout
	}
	defer root.Close()
	lookup := map[string]bool{}
	subset := &Library{Images: map[string]*Record{}}
	for _, k := range ordered {
		if _, ok := catalog[k].Positions["Travel and places"]; ok {
			lookup[k] = true
			subset.Images[k] = &Record{}
		}
		if len(lookup) == 20 {
			break
		}
	}
	snap, e := inspect(root, lookup)
	if e != nil {
		return e
	}
	r, e := status(snap, &archive{entries: map[string]receipt{}}, subset)
	if e != nil {
		return e
	}
	c.latest = &r
	c.notice = fmt.Sprintf("Read-only test found %d of the first 20 Travel and places emoji. No changes made.", r.Matched)
	return nil
}
func (c *client) runCache(mode string) error {
	if mode != "restore" && (!c.online || c.live == nil) {
		return errors.New("Connect and verify your emoji library first.")
	}
	if mode == "restore" && (c.conf.Auto || c.conf.VerifiedHash != "") {
		next := c.conf
		next.Auto = false
		next.VerifiedHash, next.VerifiedRenderer = "", 0
		if e := c.save(next); e != nil {
			return e
		}
		c.queued = false
	}
	if !c.stoppedNow() {
		return errClose
	}
	dir, e := locateCache(c.local)
	if e != nil {
		return e
	}
	guard := installer{Cache: dir, Originals: filepath.Join(c.home, "Originals"), Stopped: c.stoppedNow}
	lastCheck := time.Time{}
	if mode == "apply" {
		if c.scanned == "" && c.conf.Layout == "" {
			return errors.New("Scan Teams before your first install.")
		}
		guard.Valid = func() error {
			if time.Since(lastCheck) < time.Second {
				return nil
			}
			if c.conf.GitHub {
				// The worker serializes all syncs and installs. This snapshot is immutable.
				if c.live.Hash != c.conf.Trust.Hash || c.live.Library != githubID {
					return githubError
				}
				return nil
			}
			d, e := directory(c.conf.Approved)
			if e != nil {
				return e
			}
			defer d.Close()
			lastCheck = time.Now()
			return sameHeader(d, c.live)
		}
		if c.scanned != "" {
			guard.Layout = c.scanned
		} else {
			guard.Layout = c.conf.Layout
		}
	}
	guard.Progress = func(n, total int) {
		c.send(event{Type: "progress", Text: fmt.Sprintf("Checking emoji %d of %d…", n, total)})
	}
	r, e := guard.run(c.live, mode)
	if r.Layout != "" {
		c.latest = &r
	}
	if e != nil {
		c.scanned = ""
		return e
	}
	c.scanned = r.Layout
	if c.verifiedBefore() && (r.Incomplete != 0 || r.Skipped != 0 || r.Locked != 0 || r.Matched != r.Available) {
		next := c.conf
		next.VerifiedHash, next.VerifiedRenderer = "", 0
		if e := c.save(next); e != nil {
			return e
		}
	}
	if mode == "restore" {
		c.scanned = ""
	}
	c.notice = ""
	switch mode {
	case "apply":
		if r.Current == 0 && r.Restored == 0 && r.Available > 0 {
			c.notice = "No matching images found. Open Travel and places in Teams, leave the picker visible for a few seconds, then quit and scan again."
			return nil
		}
		next := c.conf
		next.Layout = r.Layout
		next.VerifiedHash, next.VerifiedRenderer = "", 0
		if next.GitHub && r.Incomplete == 0 && r.Skipped == 0 && r.Locked == 0 && r.Matched == r.Available {
			next.VerifiedHash, next.VerifiedRenderer = c.live.Hash, rendererVersion
		}
		if e = c.save(next); e != nil {
			return e
		}
		c.queued = false
		c.notice = fmt.Sprintf("Verified %d local images. You can reopen Teams.", r.Current)
		if r.Incomplete > 0 || r.Skipped > 0 || r.Locked > 0 {
			c.notice = fmt.Sprintf("Installed %d images. Check the missing sizes and skipped files below.", r.Current)
		} else if r.Available == 0 {
			c.notice = "The library is empty. Matching originals have been restored."
		}
	case "restore":
		c.notice = fmt.Sprintf("Restored %d images. Automatic installs are off.", r.Restored)
	case "scan":
		c.notice = fmt.Sprintf("Found %d of %d assignments. No changes made.", r.Matched, r.Available)
	}
	return nil
}
func thumb(r *Record, full bool) (string, error) {
	j, e := prepare(r)
	if e != nil {
		return "", e
	}
	n := 1
	if full {
		n = 300
	}
	b, e := j.raw.encode(64, n, 1)
	if e != nil {
		return "", e
	}
	return "data:image/png;base64," + base64.StdEncoding.EncodeToString(b), nil
}
func (c *client) preview(cmd command) error {
	if c.live == nil || c.live.Hash != cmd.Release || len(cmd.Slots) > 32 {
		return nil
	}
	pics := map[string]string{}
	for _, k := range cmd.Slots {
		if r := c.live.Images[k]; r != nil {
			if p, e := thumb(r, cmd.Animate && len(cmd.Slots) == 1); e == nil {
				pics[k] = p
			}
		}
	}
	mode := ""
	if cmd.Animate {
		mode = "play"
	}
	c.send(event{Type: "images", Text: mode, Revision: c.live.Hash, Images: pics})
	return nil
}
func (c *client) tick() {
	_ = c.checkAndInstall()
	c.publishView()
}

func (c *client) checkAndInstall() error {
	c.stopped = c.stoppedNow()
	if c.stopped && !c.wasStopped && c.conf.Auto {
		c.queued = true
	}
	c.wasStopped = c.stopped
	if e := c.sync(); e != nil {
		return e
	}
	if c.online && c.queued && c.stopped && c.conf.Auto {
		c.queued = false
		c.send(event{Type: "progress", Text: "Checking approved changes…"})
		if c.conf.GitHub && c.conf.Layout == "" && c.scanned == "" {
			if e := c.runCache("scan"); e != nil {
				c.notice = "Open Teams and sign in once, then quit Teams. " + userError(e)
				c.queued = errors.Is(e, errClose) || errors.Is(e, errBusy)
				return e
			}
		}
		if e := c.runCache("apply"); e != nil {
			c.notice = "Automatic install paused. " + userError(e)
			if errors.Is(e, errClose) || errors.Is(e, errBusy) {
				c.queued = true
			}
			return e
		}
	}
	c.checkApp()
	return nil
}
func (c *client) act(cmd command) error {
	c.stopped = c.stoppedNow()
	switch cmd.Action {
	case "open":
		if e := c.start(); e != nil {
			c.problem = userError(e)
			return e
		}
		c.tick()
		return nil
	case "tick":
		c.tick()
		return nil
	case "getUpdate":
		if !c.online || c.update == nil || cmd.Code != c.update.tag || c.live == nil || cmd.Release != c.live.Hash {
			return errApp
		}
		file, e := c.update.stage()
		if e != nil {
			return e
		}
		if revealInstaller(file) != nil {
			return errors.New("Could not open File Explorer.")
		}
		c.notice = "Close EmoteSwap and run the selected installer."
		return nil
	case "github":
		c.send(event{Type: "progress", Text: "Downloading the GitHub library…"})
		first := c.conf.Approved == "" && !c.conf.GitHub && cmd.Enabled
		if err := c.githubSync(); err != nil {
			return err
		}
		if first {
			next := c.conf
			next.Auto = true
			if err := c.save(next); err != nil {
				return err
			}
			c.queued = true
			if c.stopped {
				c.tick()
			}
		}
		if c.releases != nil {
			c.checkApp()
		}
		return nil
	case "refresh":
		c.nextGitHub = time.Time{}
		c.nextReleaseCheck = time.Time{}
		return c.checkAndInstall()
	case "connect":
		e := c.connect(cmd.folder, cmd.Code)
		c.checkApp()
		return e
	case "inbox":
		if c.conf.GitHub {
			return wrongInbox
		}
		if cmd.folder == "" {
			return nil
		}
		if c.live == nil || !c.online {
			return invalidRelease
		}
		if !separate(cmd.folder, c.home) {
			return wrongInbox
		}
		d, e := openInbox(c.conf.Approved, cmd.folder, c.live)
		if e != nil {
			return e
		}
		d.Close()
		next := c.conf
		next.Inbox = cmd.folder
		if e = c.save(next); e != nil {
			return e
		}
		c.checkInbox()
		c.notice = "Suggestions connected. Submissions go to the publisher for review."
		return nil
	case "unlinkInbox":
		next := c.conf
		next.Inbox = ""
		if e := c.save(next); e != nil {
			return e
		}
		c.checkInbox()
		c.draft = nil
		c.notice = "Suggestions disconnected. Approved sync continues."
		return nil
	case "disconnect":
		c.update = nil
		if e := c.save(configuration{}); e != nil {
			return e
		}
		c.online = false
		c.canSuggest = false
		c.queued = false
		c.draft = nil
		c.live = nil
		c.latest = nil
		c.scanned = ""
		c.problem = ""
		c.inboxNote = ""
		c.notice = "Disconnected. Restore remains available on this PC."
		return nil
	case "auto":
		if cmd.Enabled && ((!c.conf.GitHub && c.conf.Layout == "") || !c.online || c.live == nil) {
			return errors.New("Verify a manual install first.")
		}
		next := c.conf
		next.Auto = cmd.Enabled
		if e := c.save(next); e != nil {
			return e
		}
		c.queued = cmd.Enabled
		c.notice = "Automatic installs off. The picker still follows approved releases."
		if cmd.Enabled {
			c.notice = "Automatic installs on while EmoteSwap is open and Teams is closed."
		}
		return nil
	case "scan", "apply", "restore":
		if cmd.Action == "scan" && !c.conf.GitHub && c.conf.Approved == "" {
			return c.preflight()
		}
		if cmd.Action != "restore" {
			if e := c.sync(); e != nil {
				return e
			}
			if c.live == nil || cmd.Release != c.live.Hash {
				return changedRelease
			}
			if cmd.Action == "apply" && c.scanned == "" {
				return errors.New("Scan Teams again to review this installation.")
			}
		}
		return c.runCache(cmd.Action)
	case "images":
		return c.preview(cmd)
	case "picture":
		c.draft = nil
		if !c.canSuggest || len(cmd.Image) > 21333336 {
			return errArt
		}
		raw, e := base64.StdEncoding.DecodeString(cmd.Image)
		if e != nil {
			return errArt
		}
		r, e := normalize(raw, cmd.Animate)
		if e != nil {
			return e
		}
		p, e := thumb(r, true)
		if e != nil {
			return e
		}
		c.draft = r
		c.send(event{Type: "draft", Text: p})
		return nil
	case "discard":
		c.draft = nil
		return nil
	case "suggest":
		if !c.canSuggest || c.live == nil {
			return wrongInbox
		}
		if cmd.Release != c.live.Hash {
			return changedRelease
		}
		p, e := c.live.proposal(cmd.Kind, cmd.Slot, cmd.Dest, cmd.Alias, c.draft)
		if e != nil {
			return e
		}
		if e = submit(c.conf.Approved, c.conf.Inbox, c.live, p); e != nil {
			return e
		}
		c.draft = nil
		c.notice = "Saved in Suggestions. OneDrive will sync it for review."
		c.send(event{Type: "submitted"})
		return nil
	}
	return errors.New("Unknown action.")
}
func userError(e error) string {
	var path *os.PathError
	var link *os.LinkError
	if errors.As(e, &path) || errors.As(e, &link) {
		return "File unavailable. Check OneDrive, folder permissions and free space."
	}
	return e.Error()
}
