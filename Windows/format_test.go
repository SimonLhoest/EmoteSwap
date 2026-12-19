package main

import (
	"bytes"
	"crypto/sha256"
	"hash/crc32"
	"image"
	"image/color"
	"image/draw"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

const beach = "1f3d6_beachwithumbrella"

func testKey(slot string, w int, strip bool) []byte {
	mode := ""
	if strip {
		mode = "_anim"
	}
	return []byte("1/0/_dk_https://teams.microsoft.com https://teams.microsoft.com " + prefixCDN + slot + "/default/" + strconv.Itoa(w) + mode + "_f.png?v=v12")
}
func testMeta(body []byte, coding string) []byte {
	return testMetaWithHeaders(body, coding, "")
}
func testMetaWithHeaders(body []byte, coding, fields string) []byte {
	b := make([]byte, 32)
	typ := ""
	if coding != "" {
		typ = "Content-Encoding: " + coding + "\x00"
	}
	lines := "HTTP/1.1 200 OK\x00Content-Type: image/png\x00" + typ + fields + "Cache-Control: public, max-age=3600\x00Content-Length: " + strconv.Itoa(len(body)) + "\x00\x00"
	le.PutUint32(b[28:], uint32(len(lines)))
	b = append(b, lines...)
	for len(b)%4 != 0 {
		b = append(b, 0)
	}
	b = append(b, []byte("zzzz")...)
	le.PutUint32(b, uint32(len(b)-4))
	return b
}
func testPNG(t *testing.T, w, frames int) []byte {
	canvas := image.NewNRGBA(image.Rect(0, 0, w, w*frames))
	draw.Draw(canvas, canvas.Rect, image.NewUniform(color.NRGBA{22, 132, 195, 254}), image.Point{}, draw.Src)
	b, e := onePNG(canvas)
	must(t, e)
	return b
}
func testSimple(k, b, m []byte) []byte {
	out := le.AppendUint64(nil, simpleMagic)
	out = le.AppendUint32(out, 5)
	out = le.AppendUint32(out, uint32(len(k)))
	out = le.AppendUint32(out, cacheHash(k))
	out = le.AppendUint32(out, 0)
	out = append(out, k...)
	out = append(out, b...)
	out = le.AppendUint64(out, simpleEnd)
	out = le.AppendUint32(out, 1)
	out = le.AppendUint32(out, crc32.ChecksumIEEE(b))
	out = le.AppendUint64(out, 0)
	out = append(out, m...)
	d := sha256.Sum256(k)
	out = append(out, d[:]...)
	out = le.AppendUint64(out, simpleEnd)
	out = le.AppendUint32(out, 3)
	out = le.AppendUint32(out, crc32.ChecksumIEEE(m))
	out = le.AppendUint32(out, uint32(len(m)))
	return le.AppendUint32(out, 0)
}
func TestStorage(t *testing.T) {
	raw := testPNG(t, 20, 1)
	for _, enc := range []string{"", "gzip", "br"} {
		for _, n := range []int{0, 1507, 66000, 390000} {
			p, e := pack(raw, enc, n)
			if e != nil {
				t.Fatalf("packing %s %d %v", enc, n, e)
			}
			decoded, e := unpack(p, enc)
			must(t, e)
			if n > 0 && len(p) != n {
				t.Fatal(n)
			}
			_, e = validateRaster(decoded, target{slot: beach, edge: 20})
			must(t, e)
			m := testMeta(p, enc)
			info, e := metadata(m, len(p))
			must(t, e)
			newer := info.resize(m, 4400931)
			nv, e := metadata(newer, 4400931)
			must(t, e)
			if !bytes.Equal(nv.resize(newer, len(p)), m) {
				t.Fatal("metadata not reversible")
			}
			k := testKey(beach, 20, false)
			full := testSimple(k, p, m)
			item, e := simpleEntry(full, simpleName(k))
			must(t, e)
			newerItem, e := item.compose(p, 20)
			must(t, e)
			if !bytes.Equal(newerItem.simple, full) {
				t.Fatal("Not reversible")
			}
			for _, idx := range []int{0, 8, 15, 16, 30, len(k) + 26, len(full) - 40, len(full) - 16, len(full) - 10} {
				damaged := bytes.Clone(full)
				damaged[idx] ^= 128
				if _, e := simpleEntry(damaged, simpleName(k)); e == nil {
					t.Fatalf("Accepted invalid file at %d", idx)
				}
			}
		}
	}
	k := string(testKey(beach, 20, false))
	for _, s := range []string{"https://example.org/a?" + k, strings.Replace(k, "https://teams.public.", "https://bad.", 1), strings.Replace(k, beach, "unknown", 1), k + "#x", k + "&token=x", strings.Replace(k, "/default/", "/../", 1)} {
		if _, ok := parseKey([]byte(s)); ok {
			t.Fatal("Accepted unrelated key")
		}
	}
}
func testBlock(t *testing.T, dir string, k, b, m []byte, external bool) {
	t.Helper()
	index := make([]byte, indexStart+4*65536)
	le.PutUint32(index, indexMagic)
	le.PutUint32(index[4:], 0x30000)
	le.PutUint32(index[8:], 1)
	header := func(file, size int) []byte {
		h := make([]byte, 8192+16*size)
		le.PutUint32(h, blockMagic)
		le.PutUint32(h[4:], 0x20000)
		le.PutUint16(h[8:], uint16(file))
		le.PutUint32(h[12:], uint32(size))
		le.PutUint32(h[16:], 2)
		le.PutUint32(h[20:], 16)
		h[80] = 0xff
		h[81] = 0xff
		return h
	}
	a := header(1, 256)
	c := header(2, 1024)
	d := header(3, 4096)
	if len(k) > 415 || len(m) > 1024 || len(b) > 16384 && !external {
		t.Fatal("fixture too large")
	}
	h := cacheHash(k)
	le.PutUint32(index[368+4*(h&65535):], 0xa1010004)
	desc := a[8192+4*256:]
	le.PutUint32(desc, h)
	le.PutUint32(desc[8:], 0x90000006)
	le.PutUint32(desc[32:], uint32(len(k)))
	le.PutUint32(desc[40:], uint32(len(m)))
	le.PutUint32(desc[44:], uint32(len(b)))
	le.PutUint32(desc[56:], 0xb0020001)
	copy(c[8192+1024:], m)
	files := map[string][]byte{"index": index, "data_1": a, "data_2": c, "data_3": d}
	if external {
		le.PutUint32(desc[60:], 0x800000be)
		files["f_0000be"] = b
	} else {
		le.PutUint32(desc[60:], 0xc0030008|uint32((len(b)-1)/4096)<<24)
		copy(d[8192+8*4096:], b)
	}
	le.PutUint32(desc[92:], cacheHash(desc[:92]))
	copy(desc[96:], k)
	for name, data := range files {
		must(t, os.WriteFile(filepath.Join(dir, name), data, 0600))
	}
}
func testRoot(t *testing.T, d string) *os.Root {
	r, e := os.OpenRoot(d)
	must(t, e)
	t.Cleanup(func() { r.Close() })
	return r
}
func TestBlockBoundaries(t *testing.T) {
	for _, external := range []bool{true, false} {
		d := t.TempDir()
		key := testKey(beach, 30, false)
		size := 1455
		if external {
			size = 20321
		}
		raw, e := pack(testPNG(t, 30, 1), "br", size)
		must(t, e)
		testBlock(t, d, key, raw, testMeta(raw, "br"), external)
		root := testRoot(t, d)
		want := map[string]bool{beach: true}
		s, e := inspect(root, want)
		must(t, e)
		if len(s.entries) != 1 {
			t.Fatalf("unexpected count %+v", s)
		}
		old := s.entries[0]
		r := old.block.location
		path := filepath.Join(d, r.file)
		original := fileForTest(t, path)
		m := image.NewNRGBA(image.Rect(0, 0, 30, 30))
		m.Set(15, 15, color.RGBA{R: 255, A: 255})
		small, e := onePNG(m)
		must(t, e)
		fresh, e := pack(small, "br", size)
		must(t, e)
		if blockReplace(root, old, fresh[:len(fresh)-1]) == nil {
			t.Fatal("Changed allocation")
		}
		must(t, blockReplace(root, old, fresh))
		expected := bytes.Clone(original)
		copy(expected[r.pos:], fresh)
		if !bytes.Equal(expected, fileForTest(t, path)) {
			t.Fatal("Touched the surrounding region")
		}
		if blockReplace(root, old, raw) == nil {
			t.Fatal("Overwrote changed bytes")
		}
		s, e = inspect(root, want)
		must(t, e)
		must(t, blockReplace(root, s.entries[0], raw))
		if !bytes.Equal(original, fileForTest(t, path)) {
			t.Fatal("Not restored")
		}
		index := fileForTest(t, filepath.Join(d, "index"))
		index[32] = 1
		must(t, os.WriteFile(filepath.Join(d, "index"), index, 0600))
		if _, e := inspect(root, want); e == nil {
			t.Fatal("Opened active block cache")
		}
		if blockReplace(root, old, fresh) == nil {
			t.Fatal("Changed busy cache")
		}
	}
}
