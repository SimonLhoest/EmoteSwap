package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestGitHubLibrary(t *testing.T) {
	raw, e := os.ReadFile("../Library/manifest.json")
	must(t, e)
	dir := t.TempDir()
	fetch := func(path string) ([]byte, error) {
		if os.Getenv("LIVE_TEST") == "1" {
			return fetchGitHub(context.Background(), path, 16000000)
		}
		return os.ReadFile(filepath.Join("../Library", path))
	}
	l, e := githubLibrary(raw, Pin{}, dir, fetch)
	must(t, e)
	var manifest githubCatalog
	must(t, json.Unmarshal(raw, &manifest))
	if len(l.Images) != len(manifest.Emotes) {
		t.Fatal("dropped image")
	}
	for _, entry := range manifest.Emotes {
		job, e := prepare(l.Images[entry.Slot])
		must(t, e)
		if len(job.raw.Frames) != entry.Frames {
			t.Fatal(entry.File)
		}
	}
	_, e = githubLibrary(raw, l.pin(), dir, nil)
	must(t, e)
	if len(manifest.Emotes) == 0 {
		return
	}
	for _, kind := range []string{"duplicate", "path", "corrupt", "rollback", "remove", "change", "offline"} {
		t.Run(kind, func(t *testing.T) {
			var next githubCatalog
			must(t, json.Unmarshal(raw, &next))
			next.Generation++
			switch kind {
			case "duplicate":
				next.Emotes = append(next.Emotes, next.Emotes[0])
			case "path":
				next.Emotes[0].File = "emojis/../../other.webp"
			case "corrupt":
				next.Emotes[0].SHA256 = sha([]byte("bad"))
			case "rollback":
				next.Generation--
			case "remove":
				next.Emotes = next.Emotes[1:]
			case "change":
				next.Emotes[0].Alias = "updated_alias_test"
			case "offline":
				next.Emotes[0].SHA256 = sha([]byte("offline"))
			}
			b, e := json.Marshal(next)
			must(t, e)
			result, e := githubLibrary(b, l.pin(), dir, func(p string) ([]byte, error) {
				if kind == "offline" {
					return nil, githubError
				}
				return []byte("damaged"), nil
			})
			if kind == "remove" {
				must(t, e)
				if len(result.Images) != len(l.Images)-1 {
					t.Fatal("removal")
				}
			} else if kind == "change" {
				must(t, e)
				if result.Images[next.Emotes[0].Slot].Alias != "updated_alias_test" {
					t.Fatal("alias")
				}
			} else if e == nil {
				t.Fatal("invalid update accepted")
			}
			if len(l.Images) != len(manifest.Emotes) {
				t.Fatal("original changed")
			}
		})
	}
}

func TestGitHubOnline(t *testing.T) {
	if os.Getenv("LIVE_CLIENT") != "1" {
		t.Skip("live GitHub check disabled")
	}
	c := &client{home: testDir(t), stoppedNow: func() bool { return false }, send: func(event) {}}
	must(t, c.act(command{Action: "github"}))
	if !c.conf.GitHub || c.live == nil || !c.online {
		t.Fatal("connection")
	}
	restart := &client{home: c.home, stoppedNow: c.stoppedNow, send: c.send}
	must(t, restart.start())
	if restart.live == nil || restart.live.Hash != c.live.Hash {
		t.Fatal("offline startup")
	}
	must(t, restart.sync())
	must(t, restart.act(command{Action: "disconnect"}))
	if restart.live != nil || restart.conf.GitHub {
		t.Fatal("disconnect")
	}
}

func TestPublishedGitHubRelease(t *testing.T) {
	if os.Getenv("LIVE_RELEASE") != "1" {
		t.Skip("requires published release")
	}
	for _, arch := range []string{"amd64", "arm64"} {
		app, err := githubApp("2.8", arch)
		must(t, err)
		if app == nil || app.tag != appVersion {
			t.Fatal("missing verified update", arch)
		}
		current, err := githubApp(appVersion, arch)
		must(t, err)
		if current != nil {
			t.Fatal("repeat update prompt", arch)
		}
	}
}
