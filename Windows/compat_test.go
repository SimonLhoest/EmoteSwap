package main

import (
	"bytes"
	"encoding/json"
	"image/png"
	"os"
	"path/filepath"
	"testing"
)

func must(t *testing.T, e error) {
	t.Helper()
	if e != nil {
		t.Fatal(e)
	}
}
func fileForTest(t *testing.T, path string) []byte {
	t.Helper()
	b, e := os.ReadFile(path)
	must(t, e)
	return b
}

// Optional integration test. Copy only public signed assets, never modifying
// either synced folder or writing a request there.
func loadFixture(t *testing.T) (*Library, string, string) {
	t.Helper()
	src := os.Getenv("ES_TEST_APPROVED")
	in := os.Getenv("ES_TEST_INBOX")
	if src == "" || in == "" {
		t.Skip("Optional signed pack was not supplied")
	}
	dir := t.TempDir()
	inbox := t.TempDir()
	raw := fileForTest(t, filepath.Join(src, marker))
	l, e := parseHeader(raw)
	must(t, e)
	must(t, os.WriteFile(filepath.Join(dir, marker), raw, 0400))
	for k, r := range l.Slots {
		name := r.filename(k)
		must(t, os.WriteFile(filepath.Join(dir, name), fileForTest(t, filepath.Join(src, name)), 0400))
	}
	must(t, os.WriteFile(filepath.Join(inbox, inMarker), fileForTest(t, filepath.Join(in, inMarker)), 0600))
	temp := t.TempDir()
	l, e = loadLibrary(dir, l.pin(), nil, temp)
	must(t, e)
	dest, e := openInbox(dir, inbox, l)
	must(t, e)
	dest.Close()
	return l, dir, inbox
}
func TestSignedFixture(t *testing.T) {
	l, dir, inbox := loadFixture(t)
	count, moving := 0, 0
	for k, r := range l.Images {
		m, e := readPNG(r.image(), -1, 300)
		must(t, e)
		count += len(m.Frames)
		if len(m.Frames) > 1 {
			moving++
		}
		p, e := m.encode(20, 300, 1)
		must(t, e)
		delays, e := checkArt(p, 20, 300)
		must(t, e)
		if len(delays) != len(m.Frames) || sumMS(delays) != sumMS(m.Delays) {
			t.Fatal("Timing mismatch", k)
		}
		if _, e := png.Decode(bytes.NewReader(p)); e != nil {
			t.Fatal(e)
		}
	}
	t.Logf("Approved set verified. %d emoji, %d moving, %d frames with delays preserved", len(l.Images), moving, count)
	if plan := os.Getenv("ES_TEST_TRAVEL"); plan != "" {
		var items []struct {
			Slot, Alias, Name string
			Frames            int
		}
		must(t, json.Unmarshal(fileForTest(t, filepath.Join(plan, "plan.json")), &items))
		if len(items) != len(l.Images) {
			t.Fatal("Assignment count")
		}
		for _, it := range items {
			r := l.Images[it.Slot]
			if r == nil || it.Alias != r.Alias {
				t.Fatalf("Mapping changed %s", it.Slot)
			}
			d, e := checkArt(r.image(), -1, 300)
			must(t, e)
			if len(d) != it.Frames {
				t.Fatalf("%s expected %d got %d", it.Alias, it.Frames, len(d))
			}
			source := fileForTest(t, filepath.Join(plan, "assets", it.Name+".webp"))
			orig, e := importMovie(source)
			if e != nil {
				t.Fatal(it.Name, e)
			}
			if len(orig.Frames) != it.Frames {
				t.Fatal(it.Name, "WebP frame count")
			}
		}
		t.Log("All travel slots, names and frame counts match the original WebP files")
	}
	for k := range l.Images {
		req, e := l.proposal("rename", k, "", "trial-23", nil)
		must(t, e)
		must(t, submit(dir, inbox, l, req))
		break
	}
}
