package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"time"
)

const appVersion = "2.8.1"

var releaseKey, _ = base64.StdEncoding.DecodeString("9nPxKkhXUUMd7/WUO/np8ilTuarzwteKR/+IQRYQTH4=")
var errApp = errors.New("Update unavailable. Refresh and retry.")

type appRelease struct {
	tag, filename, hash string
	data                []byte
}

func parts(s string) []int {
	fields := strings.Split(s, ".")
	if len(fields) < 2 || len(fields) > 3 {
		return nil
	}
	v := make([]int, 3)
	for i, f := range fields {
		n, e := strconv.Atoi(f)
		if e != nil || n < 0 || n > 9999 || strconv.Itoa(n) != f {
			return nil
		}
		v[i] = n
	}
	return v
}
func checkApp(folder, installed, arch string, key ed25519.PublicKey) *appRelease {
	label := map[string]string{"amd64": "x64", "arm64": "ARM64"}[arch]
	if label == "" || folder == "" || len(key) != 32 || parts(installed) == nil {
		return nil
	}
	d, e := directory(filepath.Join(folder, "Installers"))
	if e != nil {
		return nil
	}
	defer d.Close()
	manifest, e := safeRead(d, "latest.json", 16384)
	if e != nil {
		return nil
	}
	return verifiedApp(manifest, installed, label, key, func(file string) ([]byte, error) { return safeRead(d, file, 64<<20) })
}
func verifiedApp(manifest []byte, installed, label string, key ed25519.PublicKey, read func(string) ([]byte, error)) *appRelease {
	if len(key) != 32 || parts(installed) == nil || label == "" {
		return nil
	}
	var env struct{ Body, Signature []byte }
	var doc struct {
		Format, Version string
		Files           map[string]string
	}
	if json.Unmarshal(manifest, &env) != nil || !ed25519.Verify(key, env.Body, env.Signature) || json.Unmarshal(env.Body, &doc) != nil || doc.Format != "EmoteSwap/app/1" || slices.Compare(parts(doc.Version), parts(installed)) <= 0 {
		return nil
	}
	file := "EmoteSwap-" + doc.Version + "-Windows-" + label + "-Setup.exe"
	h, ok := doc.Files[file]
	if !ok {
		return nil
	}
	b, e := read(file)
	if e != nil || sha(b) != h {
		return nil
	}
	return &appRelease{doc.Version, file, h, b}
}
func githubApp(installed, arch string) (*appRelease, error) {
	const base = "https://github.com/SimonLhoest/EmoteSwap/releases/latest/download/"
	client := http.Client{Timeout: 45 * time.Second, CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if req.URL.Scheme != "https" || len(via) > 5 {
			return errApp
		}
		return nil
	}}
	read := func(name string, limit int64) ([]byte, error) {
		resp, err := client.Get(base + name)
		if err != nil {
			return nil, err
		}
		defer resp.Body.Close()
		if resp.StatusCode != 200 || resp.ContentLength > limit {
			return nil, errApp
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
		if err != nil || int64(len(b)) > limit {
			return nil, errApp
		}
		return b, nil
	}
	raw, err := read("latest.json", 16384)
	if err != nil {
		return nil, err
	}
	label := map[string]string{"amd64": "x64", "arm64": "ARM64"}[arch]
	return verifiedApp(raw, installed, label, releaseKey, func(name string) ([]byte, error) { return read(name, 64<<20) }), nil
}

// Only the desktop worker owns client state. Fetch and verify the installer
// off that worker so a slow release download cannot delay Teams detection.
type releaseResult struct {
	offer *appRelease
	err   error
}

func (c *client) finishRelease(result releaseResult) {
	c.checkingRelease = false
	if !c.conf.GitHub {
		return
	}
	if result.err != nil {
		c.nextReleaseCheck = time.Now().Add(5 * time.Minute)
		return
	}
	c.update = result.offer
}

func (c *client) checkApp() {
	if c.conf.GitHub {
		if c.checkingRelease || time.Now().Before(c.nextReleaseCheck) {
			return
		}
		c.nextReleaseCheck = time.Now().Add(time.Hour)
		c.checkingRelease = true
		if results := c.releases; results != nil {
			go func() {
				app, err := githubApp(appVersion, runtime.GOARCH)
				results <- releaseResult{app, err}
			}()
		} else {
			app, err := githubApp(appVersion, runtime.GOARCH)
			c.finishRelease(releaseResult{app, err})
		}
		return
	}
	c.update = nil
	if c.online && c.live != nil {
		c.update = checkApp(c.conf.Approved, appVersion, runtime.GOARCH, releaseKey)
	}
}
func (r *appRelease) stage() (string, error) {
	if r == nil || sha(r.data) != r.hash {
		return "", errApp
	}
	dir, e := os.MkdirTemp("", "EmoteSwap-")
	if e != nil {
		return "", e
	}
	file := filepath.Join(dir, r.filename)
	if e = os.WriteFile(file, r.data, 0600); e != nil {
		return "", e
	}
	data, e := os.ReadFile(file)
	if e != nil || sha(data) != r.hash {
		return "", errApp
	}
	return file, nil
}

var revealInstaller = func(path string) error { return errApp }
