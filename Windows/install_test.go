package main

import (
	"bytes"
	"image"
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

func staticPack(t *testing.T) *Library {
	b, e := assets.ReadFile("assets/brand.png")
	must(t, e)
	art, e := normalize(b, true)
	must(t, e)
	art.Slot = beach
	art.Alias = "test"
	return &Library{Approved: Approved{Library: guid()}, Images: map[string]*Record{beach: art}}
}
func sampleInstall(t *testing.T, d string) installer {
	cache, err := filepath.EvalSymlinks(d)
	must(t, err)
	state, err := filepath.EvalSymlinks(t.TempDir())
	must(t, err)
	return installer{Cache: cache, Originals: state, Stopped: func() bool { return true }}
}
func writeSample(t *testing.T, d string, k, b []byte, c string) []byte {
	src := testSimple(k, b, testMeta(b, c))
	must(t, os.WriteFile(filepath.Join(d, simpleName(k)), src, 0600))
	return src
}
func TestInstallRestore(t *testing.T) {
	for _, style := range []string{"simple", "block", "external"} {
		t.Run(style, func(t *testing.T) {
			root := t.TempDir()
			k := testKey(beach, 20, false)
			n := 1460
			if style == "external" {
				n = 21008
			}
			payload, e := pack(testPNG(t, 20, 1), "gzip", n)
			must(t, e)
			if style == "simple" {
				writeSample(t, root, k, payload, "gzip")
				writeSample(t, root, testKey("ladder", 20, false), payload, "gzip")
			} else {
				testBlock(t, root, k, payload, testMeta(payload, "gzip"), style == "external")
			}
			files, e := os.ReadDir(root)
			must(t, e)
			originals := map[string][]byte{}
			for _, f := range files {
				originals[f.Name()] = fileForTest(t, filepath.Join(root, f.Name()))
			}
			active := staticPack(t)
			engine := sampleInstall(t, root)
			engine.Stopped = func() bool { return false }
			if _, e = engine.run(active, "apply"); e != errClose {
				t.Fatal(e)
			}
			engine.Stopped = func() bool { return true }
			before, e := engine.run(active, "scan")
			must(t, e)
			if before.Recognized != 1 || before.Current != 0 || before.Matched != 1 {
				t.Fatal(before)
			}
			r, e := engine.run(active, "apply")
			must(t, e)
			n = 1
			if style == "simple" {
				n = 6
			}
			if r.Current != n || r.Created != n-1 || r.Changed != 1 || r.Matched != 1 {
				t.Fatal(r)
			}
			again, e := engine.run(active, "apply")
			must(t, e)
			if again.Created+again.Changed+again.Restored != 0 || again.Current != n {
				t.Fatal("not idempotent", again)
			}
			active.Images[beach].Alias = "newname"
			r, e = engine.run(active, "apply")
			must(t, e)
			if r.Changed > 0 {
				t.Fatal("Alias change reinstalled the image")
			}
			changed, e := onePNG(image.NewNRGBA(image.Rect(0, 0, 60, 60)))
			must(t, e)
			replacement, e := normalize(changed, false)
			must(t, e)
			active.Images[beach] = replacement
			r, e = engine.run(active, "apply")
			must(t, e)
			if r.Changed != n {
				t.Fatal("Replacement", r)
			}
			delete(active.Images, beach)
			r, e = engine.run(active, "apply")
			must(t, e)
			if r.Restored != n || r.Current != 0 {
				t.Fatal("Removed assignment was not restored", r)
			}
			checkOriginals := func() {
				list, e := os.ReadDir(root)
				must(t, e)
				if len(list) != len(files) {
					t.Fatal("Generated files remain")
				}
				for name, want := range originals {
					if !bytes.Equal(want, fileForTest(t, filepath.Join(root, name))) {
						t.Fatalf("Changed original %s", name)
					}
				}
			}
			checkOriginals()
			_, e = engine.run(staticPack(t), "apply")
			must(t, e)
			r, e = engine.run(nil, "restore")
			must(t, e)
			if r.Restored != n {
				t.Fatal(r)
			}
			checkOriginals()
		})
	}
}
func TestInterruptedInstall(t *testing.T) {
	dir := t.TempDir()
	engine := sampleInstall(t, dir)
	k := testKey(beach, 20, false)
	b := testPNG(t, 20, 1)
	seed := writeSample(t, dir, k, b, "")
	p := staticPack(t)
	count := 0
	engine.Stopped = func() bool { count++; return count < 6 }
	_, e := engine.run(p, "apply")
	if e != errClose {
		t.Fatal("Did not stop for Teams", e)
	}
	engine.Stopped = func() bool { return true }
	r, e := engine.run(p, "apply")
	must(t, e)
	if r.Current != 6 {
		t.Fatal(r)
	}
	target := testKey(beach, 40, false)
	unowned := writeSample(t, dir, target, testPNG(t, 40, 1), "")
	restored, e := engine.run(nil, "restore")
	must(t, e)
	if restored.Restored != 5 || !bytes.Equal(seed, fileForTest(t, filepath.Join(dir, simpleName(k)))) || !bytes.Equal(unowned, fileForTest(t, filepath.Join(dir, simpleName(target)))) {
		t.Fatal("Restore crossed ownership boundary")
	}
}
func TestAllSixWidths(t *testing.T) {
	fixture := os.Getenv("ES_TEST_TRAVEL")
	if fixture == "" {
		t.Skip("Optional pack not supplied")
	}
	p, _, _ := loadFixture(t)
	dir := t.TempDir()
	seeds := map[string][]byte{}
	for k := range p.Images {
		for _, suffix := range []string{"_f", "_anim_f"} {
			path := filepath.Join(fixture, "all", "fixtures", k+"-30"+suffix+".png.gz")
			if _, e := os.Stat(path); os.IsNotExist(e) {
				continue
			}
			raw := fileForTest(t, path)
			key := testKey(k, 30, suffix == "_anim_f")
			seeds[simpleName(key)] = writeSample(t, dir, key, raw, "gzip")
		}
	}
	engine := sampleInstall(t, dir)
	r, e := engine.run(p, "apply")
	must(t, e)
	if r.Skipped != 0 || r.Matched != 20 || r.Incomplete != 0 || r.Current != len(seeds)*6 || r.Motion != 78 || r.Compact != 0 {
		t.Fatal(r)
	}
	t.Log(r.summary())
	for _, k := range []string{beach, "island"} {
		for _, w := range widths {
			key := testKey(k, w, false)
			name := simpleName(key)
			b := fileForTest(t, filepath.Join(dir, name))
			c, e := simpleEntry(b, name)
			must(t, e)
			raw, e := unpack(c.body, "gzip")
			must(t, e)
			d, e := checkArt(raw, w, 300)
			must(t, e)
			j, e := prepare(p.Images[k])
			must(t, e)
			for i, delay := range d {
				if delay != j.raw.Delays[i] {
					t.Fatal(k, strconv.Itoa(w), "timing")
				}
			}
		}
	}
	r, e = engine.run(nil, "restore")
	must(t, e)
	list, e := os.ReadDir(dir)
	must(t, e)
	if r.Restored != len(seeds)*6 || len(list) != len(seeds) {
		t.Fatal("restore", r)
	}
	for name, b := range seeds {
		if !bytes.Equal(fileForTest(t, filepath.Join(dir, name)), b) {
			t.Fatal("not reversible", name)
		}
	}
	t.Log("All originals restored bit for bit")
}
func TestNoEscape(t *testing.T) {
	d := t.TempDir()
	private := t.TempDir()
	k := testKey(beach, 20, false)
	b := testPNG(t, 20, 1)
	writeSample(t, private, k, b, "")
	file := simpleName(k)
	outside := filepath.Join(private, file)
	local := filepath.Join(d, file)
	if e := os.Symlink(outside, local); e == nil {
		s, e := inspect(testRoot(t, d), map[string]bool{beach: true})
		must(t, e)
		if len(s.entries) != 0 {
			t.Fatal("symlink")
		}
		must(t, os.Remove(local))
	}
	must(t, os.Link(outside, local))
	s, e := inspect(testRoot(t, d), map[string]bool{beach: true})
	must(t, e)
	if len(s.entries) != 0 {
		t.Fatal("hardlink")
	}
}

func TestReturningToStock(t *testing.T) {
	d := t.TempDir()
	key := testKey(beach, 20, false)
	body, e := pack(testPNG(t, 20, 1), "gzip", 1460)
	must(t, e)
	testBlock(t, d, key, body, testMeta(body, "gzip"), false)
	engine := sampleInstall(t, d)
	l := staticPack(t)
	_, e = engine.run(l, "apply")
	must(t, e)
	identical, e := normalize(testPNG(t, 60, 1), false)
	must(t, e)
	l.Images[beach] = identical
	r, e := engine.run(l, "apply")
	must(t, e)
	if r.Changed != 1 || r.Current != 0 {
		t.Fatal("Stock image miscounted", r)
	}
	r, e = engine.run(nil, "restore")
	must(t, e)
	if r.Restored != 0 || r.Current != 0 {
		t.Fatal("Unnecessary restoration")
	}
}

func TestColdLibrary(t *testing.T) {
	d := t.TempDir()
	engine := sampleInstall(t, d)
	l := staticPack(t)
	art := *l.Images[beach]
	l.Images = map[string]*Record{}
	for _, k := range ordered {
		if _, ok := catalog[k].Positions["Travel and places"]; ok && len(l.Images) < 20 {
			r := art
			r.Slot = k
			l.Images[k] = &r
		}
	}
	for _, host := range []string{"teams.public.onecdn.static.microsoft", "statics.teams.cdn.office.net"} {
		k := bytes.Replace(testKey("ladder", 50, false), []byte("teams.public.onecdn.static.microsoft"), []byte(host), 1)
		writeSample(t, d, k, testPNG(t, 50, 1), "")
	}
	r, e := engine.run(l, "apply")
	must(t, e)
	if r.Created != 252 || r.Matched != 20 || r.Skipped != 0 {
		t.Fatal(r)
	}
	r, e = engine.run(l, "apply")
	must(t, e)
	if r.Created+r.Changed != 0 {
		t.Fatal(r)
	}
	extra := art
	extra.Slot = "plunger"
	l.Images["plunger"] = &extra
	r, e = engine.run(l, "apply")
	must(t, e)
	if r.Matched != 21 || r.Created < 12 {
		t.Fatal(r)
	}
	r, e = engine.run(nil, "restore")
	must(t, e)
	files, e := os.ReadDir(d)
	must(t, e)
	if len(files) != 2 {
		t.Fatal(r)
	}
}
