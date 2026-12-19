package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
)

const appVersion = "2.7"

var releaseKey, _ = base64.StdEncoding.DecodeString("9nPxKkhXUUMd7/WUO/np8ilTuarzwteKR/+IQRYQTH4=")
var errApp = errors.New("Update unavailable. Refresh after OneDrive finishes syncing.")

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
	b, e := safeRead(d, file, 64<<20)
	if e != nil || sha(b) != h {
		return nil
	}
	return &appRelease{doc.Version, file, h, b}
}
func (c *client) checkApp() {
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
