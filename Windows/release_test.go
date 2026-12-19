package main

import (
	"bytes"
	"crypto/ed25519"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestUpdate(t *testing.T) {
	base := t.TempDir()
	dir := filepath.Join(base, "Installers")
	must(t, os.Mkdir(dir, 0700))
	pub, priv, e := ed25519.GenerateKey(nil)
	must(t, e)
	file := "EmoteSwap-2.10-Windows-x64-Setup.exe"
	blob := []byte("test")
	body, e := json.Marshal(map[string]any{"format": "EmoteSwap/app/1", "version": "2.10", "files": map[string]string{file: sha(blob)}})
	must(t, e)
	env, e := json.Marshal(map[string][]byte{"body": body, "signature": ed25519.Sign(priv, body)})
	must(t, e)
	must(t, os.WriteFile(filepath.Join(dir, "latest.json"), env, 0600))
	if checkApp(base, "2.7", "amd64", pub) != nil {
		t.Fatal("missing installer")
	}
	must(t, os.WriteFile(filepath.Join(dir, file), blob, 0600))
	if checkApp(base, "2.10", "amd64", pub) != nil || checkApp(base, "2.11", "amd64", pub) != nil || checkApp(base, "2.7", "arm64", pub) != nil || checkApp(base, "2.7", "amd64", releaseKey) != nil {
		t.Fatal("untrusted or inapplicable release")
	}
	r := checkApp(base, "2.7", "amd64", pub)
	if r == nil {
		t.Fatal("missing update")
	}
	must(t, os.WriteFile(filepath.Join(dir, file), []byte("modified"), 0600))
	if checkApp(base, "2.7", "amd64", pub) != nil {
		t.Fatal("tampered installer")
	}
	path, e := r.stage()
	must(t, e)
	defer os.RemoveAll(filepath.Dir(path))
	data, e := os.ReadFile(path)
	must(t, e)
	if !bytes.Equal(data, blob) {
		t.Fatal("staged altered update")
	}
}
func TestRealRelease(t *testing.T) {
	base := os.Getenv("ES_SIGNED_TEST")
	if base == "" {
		t.Skip()
	}
	for _, arch := range []string{"amd64", "arm64"} {
		if checkApp(base, "2.8", arch, releaseKey) == nil || checkApp(base, appVersion, arch, releaseKey) != nil {
			t.Fatal(arch)
		}
	}
}

func TestMacOnlyRelease(t *testing.T) {
	base := os.Getenv("ES_MAC_ONLY_TEST")
	if base == "" {
		t.Skip()
	}
	for _, arch := range []string{"amd64", "arm64"} {
		if checkApp(base, appVersion, arch, releaseKey) != nil {
			t.Fatal("Mac patch offered to Windows", arch)
		}
	}
}
