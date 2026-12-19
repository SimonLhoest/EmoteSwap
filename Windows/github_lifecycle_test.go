package main

import (
	"bytes"
	"encoding/json"
	"image/png"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// A deterministic clock boundary (c.nextGitHub) and an in-memory GitHub
// transport drive the normal client from first launch through loss of access.
type fixtureTransport func(*http.Request) (*http.Response, error)

func (f fixtureTransport) RoundTrip(req *http.Request) (*http.Response, error) { return f(req) }

func TestGitHubAutoLifecycle(t *testing.T) {
	dir := testDir(t)
	cache := filepath.Join(dir, "Packages", "MSTeams_8wekyb3d8bbwe", "LocalCache", "Microsoft", "MSTeams", "EBWebView", "WV2Profile_tfw", "Cache", "Cache_Data")
	must(t, os.MkdirAll(cache, 0700))
	initial := map[string][]byte{}
	for i, slot := range []string{"stone", "plunger"} {
		key := bytes.ReplaceAll(testKey(slot, 50, false), []byte("v12"), []byte("v13"))
		if i == 1 {
			key = bytes.ReplaceAll(key, []byte("teams.public.onecdn.static.microsoft"), []byte("statics.teams.cdn.office.net"))
		}
		body := testPNG(t, 50, 1)
		blob := testSimple(key, body, testMetaWithHeaders(body, "", "Vary: Accept-Encoding\x00Access-Control-Allow-Origin: *\x00"))
		path := filepath.Join(cache, simpleName(key))
		initial[path] = blob
		must(t, os.WriteFile(path, blob, 0600))
	}
	data := map[string][]byte{}
	for _, name := range []string{"loop.webp", "solid.webp"} {
		data["emojis/"+name] = fileForTest(t, "../Tests/Fixtures/"+name)
	}
	publish := func(n int, slots map[string]string) {
		next := githubCatalog{Version: 1, Generation: n, Emotes: []githubEntry{}}
		for _, k := range []string{"stone", beach} {
			name := slots[k]
			if name == "" {
				continue
			}
			file := "emojis/" + name
			frames := 1
			if name == "loop.webp" {
				frames = 10
			}
			next.Emotes = append(next.Emotes, githubEntry{k, "test_" + k, file, sha(data[file]), frames})
		}
		raw, err := json.Marshal(next)
		must(t, err)
		data["manifest.json"] = raw
	}
	unavailable := ""
	previous := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = previous })
	http.DefaultTransport = fixtureTransport(func(req *http.Request) (*http.Response, error) {
		dest := req.URL.String()
		if strings.HasPrefix(dest, "https://github.com/SimonLhoest/EmoteSwap/releases/latest/download/") {
			return nil, errApp
		}
		if !strings.HasPrefix(dest, githubRoot) {
			t.Fatal("unexpected request")
		}
		name := strings.TrimPrefix(dest, githubRoot)
		raw, ok := data[name]
		if !ok || name == unavailable {
			return nil, githubError
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(raw)), ContentLength: int64(len(raw)), Header: http.Header{}}, nil
	})
	active := true
	makeClient := func() *client {
		return &client{home: filepath.Join(dir, "EmoteSwap"), local: dir, send: func(event) {}, stoppedNow: func() bool { return !active }}
	}
	c := makeClient()
	check := func(expected, motion int) {
		t.Helper()
		if c.latest == nil || c.latest.Current != expected || c.latest.Motion != motion || c.latest.Incomplete != 0 || c.latest.Locked != 0 || c.latest.Skipped != 0 || c.queued || !c.online {
			t.Fatalf("bad install %+v, %q %q queued=%v", c.latest, c.problem, c.notice, c.queued)
		}
	}
	refresh := func() { c.nextGitHub = time.Time{}; c.tick() }
	verifyOriginals := func() {
		t.Helper()
		list, err := os.ReadDir(cache)
		must(t, err)
		if len(list) != len(initial) {
			t.Fatal("unexpected entries", len(list))
		}
		for f, raw := range initial {
			if !bytes.Equal(fileForTest(t, f), raw) {
				t.Fatal("original not restored")
			}
		}
	}
	publish(1, map[string]string{"stone": "loop.webp"})
	must(t, c.act(command{Action: "open"}))
	must(t, c.act(command{Action: "github", Enabled: true}))
	if !c.conf.Auto || !c.queued || !c.online {
		t.Fatal("first install not queued")
	}
	verifyOriginals()
	active = false
	c.tick()
	check(24, 24)
	if c.latest.Created != 23 || c.latest.Changed != 1 {
		t.Fatal("prefill", c.latest)
	}
	active = true
	c = makeClient()
	must(t, c.act(command{Action: "open"}))
	if c.queued || !c.verifiedBefore() {
		t.Fatal("restart requested for unchanged, verified library")
	}
	var lost string
	for _, entry := range mustReadDir(t, cache) {
		b := fileForTest(t, filepath.Join(cache, entry.Name()))
		e, err := simpleEntry(b, entry.Name())
		must(t, err)
		if e.slot == "stone" && e.edge == 100 && e.strip && bytes.Contains(e.key, []byte("cdn.office.net")) {
			lost = filepath.Join(cache, entry.Name())
		}
		if !e.info.variesByEncoding || !e.info.publicOrigin {
			t.Fatal("lost public response headers")
		}
	}
	// The same size is still on the other host. It must not hide this gap.
	if lost == "" {
		t.Fatal("missing Office strip")
	}
	must(t, os.Remove(lost))
	active = false
	must(t, c.runCache("scan"))
	if c.latest.Incomplete != 1 || c.latest.Current != 23 || c.verifiedBefore() {
		t.Fatalf("missed host-specific gap: %+v", c.latest)
	}
	c.tick()
	check(24, 24)
	if c.latest.Created != 1 {
		t.Fatal("did not repair just one variant", c.latest)
	}
	// Switching to a new manifest with an unavailable image must not remove
	// the old assignment or allow a half-applied pack, even across a restart.
	publish(2, map[string]string{"stone": "solid.webp", beach: "loop.webp"})
	unavailable = "emojis/solid.webp"
	refresh()
	if c.online || c.conf.Trust.Generation != 1 || len(c.live.Images) != 1 {
		t.Fatal("committed incomplete revision")
	}
	c = makeClient()
	must(t, c.act(command{Action: "open"}))
	if c.online || c.live == nil || len(c.live.Images) != 1 || !c.conf.Auto {
		t.Fatal("lost offline snapshot")
	}
	unavailable = ""
	active = true
	refresh()
	if !c.queued || len(c.live.Images) != 2 {
		t.Fatal("update not queued")
	}
	active = false
	c.tick()
	check(36, 12)
	publish(3, map[string]string{beach: "solid.webp"})
	refresh()
	check(12, 0)
	publish(2, map[string]string{})
	refresh()
	if c.online || c.conf.Trust.Generation != 3 {
		t.Fatal("accepted rollback")
	}
	publish(4, map[string]string{})
	refresh()
	check(0, 0)
	verifyOriginals()
	publish(5, map[string]string{"stone": "loop.webp"})
	refresh()
	check(24, 24)
	must(t, c.act(command{Action: "restore"}))
	if c.conf.Auto {
		t.Fatal("restore must disable auto")
	}
	refresh()
	verifyOriginals()
}
func mustReadDir(t *testing.T, dir string) []os.DirEntry {
	t.Helper()
	entries, e := os.ReadDir(dir)
	must(t, e)
	return entries
}

func TestShortAnimation(t *testing.T) {
	m, err := importMovie(fileForTest(t, "../Tests/Fixtures/loop.webp"))
	must(t, err)
	if len(m.Frames) != 10 || sumMS(m.Delays) != 280 {
		t.Fatal("source timing", m.Delays)
	}
	for _, edge := range widths {
		squareBytes, e := m.encode(edge, 300, 1)
		must(t, e)
		delays, e := checkArt(squareBytes, edge, 300)
		must(t, e)
		if sumMS(delays) != 280 || len(delays) != 10 || delays[0] < 11 {
			t.Fatal("changed timing", delays)
		}
		compact, e := paletteMovie(m, edge, 32)
		must(t, e)
		e = chunks(compact, func(k string, d []byte) error {
			if k == "fcTL" && be.Uint16(d[20:]) < 11 {
				t.Fatal("compact timing would be clamped")
			}
			return nil
		})
		must(t, e)
		strip, e := m.encode(edge, 300, 72)
		must(t, e)
		pic, e := png.Decode(bytes.NewReader(strip))
		must(t, e)
		last, cycles := 0, 1
		for i := 0; i < 72; i++ {
			first := m.spriteIndex(i, 72)
			if first < last {
				cycles++
			}
			last = first
			r, _, _, _ := pic.At(1, i*edge+1).RGBA()
			want, _, _, _ := m.Frames[first].At(1, 1).RGBA()
			if r != want {
				t.Fatal("wrong sprite")
			}
		}
		if cycles != 11 {
			t.Fatal("wrong number of loops", cycles)
		}
	}
}

func TestSlowReleaseDoesNotBlockSetup(t *testing.T) {
	transport := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = transport })
	started, finish := make(chan struct{}), make(chan struct{})
	http.DefaultTransport = fixtureTransport(func(req *http.Request) (*http.Response, error) {
		close(started)
		<-finish
		return nil, errApp
	})
	c := &client{conf: configuration{GitHub: true}, releases: make(chan releaseResult, 1)}
	c.checkApp()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("missing background release check")
	}
	c.nextReleaseCheck = time.Time{}
	c.checkApp()
	if !c.checkingRelease {
		t.Fatal("lost in-flight update")
	}
	close(finish)
	select {
	case res := <-c.releases:
		c.finishRelease(res)
	case <-time.After(5 * time.Second):
		t.Fatal("release check never returned")
	}
	if c.checkingRelease || c.update != nil || c.nextReleaseCheck.Before(time.Now()) {
		t.Fatal("failed check must retry later without prompting")
	}
	c.conf.GitHub = false
	c.finishRelease(releaseResult{offer: &appRelease{tag: "2.10"}})
	if c.update != nil {
		t.Fatal("stale update after disconnect")
	}
}

// Exercise the actual checkout without depending on live GitHub or a Teams
// profile. Opt in for release checks since encoding the entire pack is slower.
func TestFullPackFromEmptySlots(t *testing.T) {
	if os.Getenv("EMOTESWAP_FULL_PACK") != "1" {
		t.Skip("release check")
	}
	root := testDir(t)
	engine := sampleInstall(t, root)
	raw := fileForTest(t, "../Library/manifest.json")
	lib, err := githubLibrary(raw, Pin{}, testDir(t), func(name string) ([]byte, error) {
		return os.ReadFile(filepath.Join("../Library", name))
	})
	must(t, err)
	expected, moving := 0, 0
	for k, art := range lib.Images {
		count := len(widths) * 2
		if catalog[k].Frames > 1 {
			count *= 2
		}
		expected += count
		if art.Animate {
			moving += count
		}
	}
	// Start with an unrelated public image on each CDN.
	originals := map[string][]byte{}
	for _, host := range []string{"teams.public.onecdn.static.microsoft", "statics.teams.cdn.office.net"} {
		key := bytes.ReplaceAll(testKey("plunger", 50, false), []byte("teams.public.onecdn.static.microsoft"), []byte(host))
		pic := testPNG(t, 50, 1)
		b := testSimple(key, pic, testMetaWithHeaders(pic, "", "Vary: Accept-Encoding\x00Access-Control-Allow-Origin: *\x00"))
		path := filepath.Join(root, simpleName(key))
		originals[path] = b
		must(t, os.WriteFile(path, b, 0600))
	}
	for i := 0; i < 2; i++ {
		r, e := engine.run(lib, "apply")
		must(t, e)
		if r.Current != expected || r.Motion != moving || r.Matched != len(lib.Images) || r.Skipped+r.Locked+r.Incomplete+r.Still+r.Compact != 0 || i == 1 && r.Changed+r.Created != 0 {
			t.Fatalf("pass %d: %s (%v)", i+1, r.summary(), r.Remaining)
		}
		t.Log(r.summary())
	}
	r, e := engine.run(lib, "restore")
	must(t, e)
	if r.Restored != expected || r.Current != 0 || len(mustReadDir(t, root)) != len(originals) {
		t.Fatal(r.summary())
	}
	for path, b := range originals {
		if !bytes.Equal(b, fileForTest(t, path)) {
			t.Fatal("original changed")
		}
	}
}
