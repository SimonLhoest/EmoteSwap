package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type editor struct {
	id      string
	pub     ed25519.PublicKey
	key     ed25519.PrivateKey
	dir, in string
}

func testDir(t *testing.T) string { d, e := filepath.EvalSymlinks(t.TempDir()); must(t, e); return d }
func newEditor(t *testing.T) editor {
	pub, key, e := ed25519.GenerateKey(rand.Reader)
	must(t, e)
	ed := editor{guid(), pub, key, testDir(t), testDir(t)}
	body, _ := json.Marshal(map[string]string{"format": "EmoteSwap/suggestions/1", "library": ed.id})
	marker, _ := json.Marshal(inboxSig{Body: body, Signature: ed25519.Sign(key, body)})
	must(t, os.WriteFile(filepath.Join(ed.in, inMarker), marker, 0600))
	return ed
}
func (ed editor) release(t *testing.T, n int, slots map[string]string) (*Library, []byte) {
	a := Approved{"EmoteSwap/library/2", ed.id, n, map[string]Ref{}}
	for k, name := range slots {
		r := staticPack(t).Images[beach]
		r.Slot = k
		r.Alias = name
		r.Library = ed.id
		r.Revision = n
		b, e := json.Marshal(r)
		must(t, e)
		ref := Ref{n, sha(b)}
		a.Slots[k] = ref
		must(t, os.WriteFile(filepath.Join(ed.dir, ref.filename(k)), b, 0600))
	}
	body, _ := json.Marshal(a)
	raw, e := json.Marshal(Header{2, ed.id, ed.pub, body, ed25519.Sign(ed.key, body)})
	must(t, e)
	must(t, os.WriteFile(filepath.Join(ed.dir, marker), raw, 0600))
	l, e := parseHeader(raw)
	must(t, e)
	return l, raw
}
func TestSignedSync(t *testing.T) {
	ed := newEditor(t)
	l, raw := ed.release(t, 1, map[string]string{beach: "test"})
	root := testDir(t)
	local := testDir(t)
	running := true
	c := &client{home: root, local: local, send: func(event) {}, stoppedNow: func() bool { return !running }}
	must(t, c.act(command{Action: "open"}))
	if c.connect(ed.dir, strings.Repeat("0", 32)) == nil {
		t.Fatal("Unverified connection")
	}
	must(t, c.connect(ed.dir, code(ed.pub)))
	if !c.online || c.canSuggest || len(c.live.Images) != 1 {
		t.Fatal("bad subscription")
	}
	if c.act(command{Action: "inbox", folder: ed.dir}) == nil {
		t.Fatal("single-folder path")
	}
	other := newEditor(t)
	if c.act(command{Action: "inbox", folder: other.in}) == nil {
		t.Fatal("cross-library submission")
	}
	must(t, c.act(command{Action: "inbox", folder: ed.in}))
	if !c.canSuggest {
		t.Fatal("editor inbox")
	}
	if e := c.act(command{Action: "scan", Release: l.Hash}); !errors.Is(e, errClose) {
		t.Fatal(e)
	}
	must(t, c.act(command{Action: "suggest", Kind: "rename", Release: l.Hash, Slot: beach, Alias: "new"}))
	did, e := os.ReadDir(ed.in)
	must(t, e)
	if len(did) != 2 {
		t.Fatal("no suggestion")
	}
	if !bytes.Equal(raw, fileForTest(t, filepath.Join(ed.dir, marker))) {
		t.Fatal("changed published data")
	}
	must(t, os.Remove(filepath.Join(ed.in, inMarker)))
	next, nextB := ed.release(t, 2, map[string]string{beach: "changed"})
	c.tick()
	if c.canSuggest || !c.online || c.live.Hash != next.Hash {
		t.Fatal("missing inbox blocked following")
	}
	must(t, os.WriteFile(filepath.Join(ed.dir, marker), raw, 0600))
	if c.sync() == nil || c.online || c.live.Hash != next.Hash {
		t.Fatal("rollback accepted")
	}
	_, _ = ed.release(t, 2, map[string]string{beach: "conflict"})
	if c.sync() == nil {
		t.Fatal("conflict accepted")
	}
	later, _ := ed.release(t, 3, map[string]string{beach: "missing"})
	f := filepath.Join(ed.dir, later.Slots[beach].filename(beach))
	must(t, os.WriteFile(f, []byte("incomplete"), 0600))
	if c.sync() == nil || c.live.Hash != next.Hash {
		t.Fatal("partial release")
	}
	// Restore the exact signed record for the offline subscriber.
	_, _ = ed.release(t, 2, map[string]string{beach: "changed"})
	must(t, os.WriteFile(filepath.Join(ed.dir, marker), nextB, 0600))
	must(t, os.Remove(filepath.Join(ed.dir, marker)))
	reopened := &client{home: root, local: local, send: func(event) {}, stoppedNow: c.stoppedNow}
	must(t, reopened.act(command{Action: "open"}))
	if reopened.online || reopened.canSuggest || reopened.live == nil || reopened.live.Hash != next.Hash {
		t.Fatal("offline snapshot")
	}
}
func TestAutoApplyAndRemoval(t *testing.T) {
	ed := newEditor(t)
	l, _ := ed.release(t, 1, map[string]string{beach: "test"})
	base := testDir(t)
	home := filepath.Join(base, "EmoteSwap")
	cache := filepath.Join(base, "Packages", "MSTeams_8wekyb3d8bbwe", "LocalCache", "Microsoft", "MSTeams", "EBWebView", "WV2Profile_tfw", "Cache", "Cache_Data")
	must(t, os.MkdirAll(cache, 0700))
	k := testKey(beach, 20, false)
	original := writeSample(t, cache, k, testPNG(t, 20, 1), "")
	active := false
	c := client{home: home, local: base, send: func(event) {}, stoppedNow: func() bool { return !active }}
	must(t, c.act(command{Action: "open"}))
	must(t, c.connect(ed.dir, code(ed.pub)))
	auto := command{Action: "auto", Enabled: true}
	if c.act(auto) == nil || c.act(command{Action: "apply", Release: l.Hash}) == nil {
		t.Fatal("missing first review")
	}
	must(t, c.act(command{Action: "scan", Release: l.Hash}))
	must(t, c.act(command{Action: "apply", Release: l.Hash}))
	if c.latest.Current != 6 {
		t.Fatal(c.latest)
	}
	must(t, c.act(auto))
	active = true
	_, _ = ed.release(t, 2, map[string]string{})
	c.tick()
	list, e := os.ReadDir(cache)
	must(t, e)
	if len(list) != 6 || len(c.live.Images) != 0 {
		t.Fatal("wrote during Teams session")
	}
	active = false
	c.tick()
	if c.latest == nil || c.latest.Restored != 6 || !bytes.Equal(fileForTest(t, filepath.Join(cache, simpleName(k))), original) {
		t.Fatal("did not restore", c.latest, c.problem, c.notice)
	}
	_, _ = ed.release(t, 3, map[string]string{beach: "back"})
	c.tick()
	if c.latest.Current != 6 {
		t.Fatal("did not automatically install new slot")
	}
	must(t, c.act(command{Action: "restore"}))
	if c.conf.Auto || c.latest.Current != 0 {
		t.Fatal("restore did not pause installs")
	}
}
func TestInterface(t *testing.T) {
	html := appHTML(guid())
	if len(html) > 1950000 || len(html) < 150000 || strings.Contains(html, "@@") || strings.Contains(html, "https://") {
		t.Fatal("Unexpected UI content")
	}
	if !strings.Contains(html, "window.EmoteReceive") || !strings.Contains(html, "script-src 'nonce-") {
		t.Fatal("Missing local UI or content policy")
	}
}
func TestRenderInterface(t *testing.T) {
	// Optional local UI fixture. No account identity or publisher material.
	output := os.Getenv("ES_TEST_UI")
	if output == "" {
		t.Skip("Local interface render disabled")
	}
	pack, _, _ := loadFixture(t)
	html := appHTML(guid())
	v := state{Approved: "EmoteSwap", Inbox: "EmoteSwap Suggestions", Publisher: "0000-0000-0000-0000-0000-0000-0000-0000", Revision: "test", Signed: true, Ready: true, Stopped: true, Items: []tile{}, Result: &report{Layout: "Simple files", Matched: 20, Available: 20, Current: 126, Motion: 78, Coverage: map[string]string{}}}
	previews := map[string]string{}
	for _, k := range ordered {
		if r := pack.Images[k]; r != nil {
			v.Items = append(v.Items, tile{k, r.Alias, r.Animate && bytes.Contains(r.image(), []byte("acTL"))})
			im, e := thumb(r, false)
			must(t, e)
			previews[k] = im
			v.Result.Coverage[k] = "20, 30, 40, 50, 60, 100"
		}
	}
	b, e := json.Marshal(map[string]any{"view": v, "images": previews})
	must(t, e)
	must(t, os.WriteFile(filepath.Join(output, "preview.html"), []byte(html), 0600))
	must(t, os.WriteFile(filepath.Join(output, "fixture.json"), b, 0600))
}

func TestUnconnectedReadOnly(t *testing.T) {
	base := testDir(t)
	home := filepath.Join(base, "EmoteSwap")
	root := filepath.Join(base, "Packages", "MSTeams_8wekyb3d8bbwe", "LocalCache", "Microsoft", "MSTeams", "EBWebView", "WV2Profile_tfw", "Cache", "Cache_Data")
	must(t, os.MkdirAll(root, 0700))
	key := testKey(beach, 20, false)
	raw := writeSample(t, root, key, testPNG(t, 20, 1), "")
	c := client{local: base, home: home, send: func(event) {}, stoppedNow: func() bool { return true }}
	must(t, c.act(command{Action: "open"}))
	must(t, c.act(command{Action: "scan"}))
	if c.latest.Matched != 1 || c.latest.Available != 20 || len(c.latest.Missing) != 19 || c.scanned != "" || c.live != nil {
		t.Fatal("Read-only preflight", c.latest)
	}
	if e := c.act(command{Action: "apply"}); e == nil {
		t.Fatal("Preflight allowed an install")
	}
	if !bytes.Equal(raw, fileForTest(t, filepath.Join(root, simpleName(key)))) {
		t.Fatal("Changed cache during read-only check")
	}
	list, e := os.ReadDir(home)
	must(t, e)
	if len(list) != 0 {
		t.Fatal("Scan saved state")
	}
}
