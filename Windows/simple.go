package main

import (
	"bytes"
	"crypto/sha1" // Required filename convention for existing Chromium Simple files.
	"crypto/sha256"
	"fmt"
	"hash/crc32"
	"io"
	"os"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

const simpleMagic uint64 = 0xfcfb6d1ba7725c30
const simpleEnd uint64 = 0xf4fa6f45970d41d8
const maxEntry = 8500000

var simplePattern = regexp.MustCompile(`^[a-f0-9]{16}_0$`)

func simpleName(key []byte) string {
	v := sha1.Sum(key)
	return fmt.Sprintf("%016x_0", le.Uint64(v[:]))
}

// Match Chromium's existing non-security key identifier. Never infer
// another size unless both identifiers match the installed public image.
func cacheHash(b []byte) uint32 {
	h := uint32(len(b))
	for len(b) >= 4 {
		h += uint32(le.Uint16(b))
		tmp := uint32(le.Uint16(b[2:]))<<11 ^ h
		h = h<<16 ^ tmp
		h += h >> 11
		b = b[4:]
	}
	switch len(b) {
	case 3:
		h += uint32(le.Uint16(b))
		h ^= h << 16
		h ^= uint32(int32(int8(b[2]))) << 18
		h += h >> 11
	case 2:
		h += uint32(le.Uint16(b))
		h ^= h << 11
		h += h >> 17
	case 1:
		h += uint32(int32(int8(b[0])))
		h ^= h << 10
		h += h >> 1
	}
	h ^= h << 3
	h += h >> 5
	h ^= h << 4
	h += h >> 17
	h ^= h << 25
	h += h >> 6
	return h
}

type entry struct {
	target
	key           []byte
	body          []byte
	meta          []byte
	info          pngInfo
	shape         int
	matchedDigest bool
	simple        []byte // present only for a validated single-file PNG
	block         *blockRef
	newSize       bool
}

func (e *entry) id() string { return sha(e.key) }
func (e *entry) data() []byte {
	if e.simple != nil {
		return e.simple
	}
	return e.body
}
func checkedEntry(key, body, meta []byte) (*entry, error) {
	t, ok := parseKey(key)
	if !ok {
		return nil, errCache
	}
	p, e := metadata(meta, len(body))
	if e != nil {
		return nil, errCache
	}
	raw, e := unpack(body, p.coding)
	if e != nil {
		return nil, e
	}
	h, e := validateRaster(raw, t)
	if e != nil {
		return nil, e
	}
	return &entry{target: t, key: key, body: body, meta: meta, info: p, shape: h, matchedDigest: p.matches(body, raw)}, nil
}
func simpleKey(f *os.File) ([]byte, error) {
	var b [24]byte
	if _, e := io.ReadFull(f, b[:]); e != nil || le.Uint64(b[:]) != simpleMagic || le.Uint32(b[8:]) != 5 {
		return nil, errCache
	}
	n := int(le.Uint32(b[12:]))
	if n <= 0 || n > 1024 {
		return nil, errCache
	}
	key := make([]byte, n)
	if _, e := io.ReadFull(f, key); e != nil {
		return nil, errCache
	}
	return key, nil
}
func simpleEntry(b []byte, name string) (*entry, error) {
	if len(b) < 130 || len(b) > maxEntry || le.Uint64(b) != simpleMagic || le.Uint32(b[8:]) != 5 {
		return nil, errCache
	}
	start := 24 + int(le.Uint32(b[12:]))
	if start <= 24 || start > 1048 || start+48 >= len(b) {
		return nil, errCache
	}
	key := b[24:start]
	if simpleName(key) != name || le.Uint32(b[16:]) != cacheHash(key) {
		return nil, errCache
	}
	tail := len(b) - 24
	flags := le.Uint32(b[tail+8:])
	if le.Uint64(b[tail:]) != simpleEnd || flags&^uint32(3) != 0 {
		return nil, errCache
	}
	end := tail
	if flags&2 != 0 {
		end -= 32
		d := sha256.Sum256(key)
		if !bytes.Equal(d[:], b[end:tail]) {
			return nil, errCache
		}
	}
	mid := end - int(le.Uint32(b[tail+16:]))
	stop := mid - 24
	if stop < start+20 || le.Uint64(b[stop:]) != simpleEnd {
		return nil, errCache
	}
	info, body := b[mid:end], b[start:stop]
	if flags&1 != 0 && le.Uint32(b[tail+12:]) != crc32.ChecksumIEEE(info) {
		return nil, errCache
	}
	mode := le.Uint32(b[stop+8:])
	if mode > 1 || mode == 1 && le.Uint32(b[stop+12:]) != crc32.ChecksumIEEE(body) {
		return nil, errCache
	}
	entry, e := checkedEntry(key, body, info)
	if e != nil {
		return nil, e
	}
	entry.simple = b
	return entry, nil
}
func (e *entry) compose(body []byte, edge int) (*entry, error) {
	if e.simple == nil || len(body) > maxPayload {
		return nil, errCache
	}
	key := e.key
	if edge != e.edge {
		if !e.info.public || !e.canExtend || !slices.Contains(widths, edge) || !slices.Contains(widths, e.edge) {
			return nil, errCache
		}
		key = append(bytes.Clone(e.key[:e.digits]), strconv.Itoa(edge)...)
		key = append(key, e.key[e.digits+len(strconv.Itoa(e.edge)):]...)
	}
	t, ok := parseKey(key)
	if !ok || t.edge != edge || t.slot != e.slot || t.strip != e.strip {
		return nil, errCache
	}
	info := e.info.resize(e.meta, len(body))
	p, err := metadata(info, len(body))
	if err != nil || !bytes.Equal(p.resize(info, len(e.body)), e.meta) {
		return nil, errCache
	}
	out := bytes.Clone(e.simple[:24])
	le.PutUint32(out[12:], uint32(len(key)))
	le.PutUint32(out[16:], cacheHash(key))
	out = append(out, key...)
	out = append(out, body...)
	first := 24 + int(le.Uint32(e.simple[12:])) + len(e.body)
	footer := bytes.Clone(e.simple[first : first+24])
	if le.Uint32(footer[8:])&1 != 0 {
		le.PutUint32(footer[12:], crc32.ChecksumIEEE(body))
	}
	out = append(out, footer...)
	out = append(out, info...)
	tail := bytes.Clone(e.simple[len(e.simple)-24:])
	flags := le.Uint32(tail[8:])
	if flags&2 != 0 {
		d := sha256.Sum256(key)
		out = append(out, d[:]...)
	}
	if flags&1 != 0 {
		le.PutUint32(tail[12:], crc32.ChecksumIEEE(info))
	}
	le.PutUint32(tail[16:], uint32(len(info)))
	out = append(out, tail...)
	fresh, err := simpleEntry(out, simpleName(key))
	if err != nil || fresh.shape != e.shape {
		return nil, errCache
	}
	fresh.newSize = e.newSize || edge != e.edge
	return fresh, nil
}
func vacant(root *os.Root, name string) bool {
	if !simplePattern.MatchString(name) {
		return false
	}
	for _, suffix := range []string{"0", "1", "s"} {
		if _, e := root.Lstat(name[:len(name)-1] + suffix); !os.IsNotExist(e) {
			return false
		}
	}
	return true
}
func hostFor(key []byte) string {
	if bytes.Contains(key, []byte(prefixCDN)) {
		return "OneCDN"
	}
	return "Office"
}

// Build a local plan from an observed public emoji partition. Only the
// built-in catalogue supplies paths. Never copy an unrelated validator.
func (e *entry) plan(id string, frames int, tag string) *entry {
	if e.simple == nil || !e.canExtend || !e.info.seedable || frames < 1 || frames > 300 || !slotOK(id) {
		return nil
	}
	at := bytes.LastIndex(e.key, []byte("/"+e.slot+"/default/"))
	if at < 0 {
		return nil
	}
	suffix := "_f.png?v=" + tag
	if frames > 1 {
		suffix = "_anim" + suffix
	}
	key := []byte(string(e.key[:at]) + "/" + id + "/default/50" + suffix)
	t, ok := parseKey(key)
	if !ok || !t.canExtend || t.slot != id {
		return nil
	}
	enc := ""
	if e.info.coding != "" {
		enc = "content-encoding: " + e.info.coding + "\x00"
	}
	// The browser stores a separate request-variant record. Dropping
	// the corresponding Vary field makes a freshly prepared image miss.
	if e.info.variesByEncoding {
		enc += "vary: accept-encoding\x00"
	}
	if e.info.publicOrigin {
		enc += "access-control-allow-origin: *\x00"
	}
	hdr := "HTTP/1.1 200 OK\x00content-type: image/png\x00" + enc + "cache-control: public, max-age=31536000\x00content-length: " + strconv.Itoa(len(e.body)) + "\x00\x00"
	b := bytes.Clone(e.meta[:e.info.start])
	le.PutUint32(b[e.info.start-4:], uint32(len(hdr)))
	b = append(b, hdr...)
	for len(b)%4 != 0 {
		b = append(b, 0)
	}
	b = append(b, e.meta[e.info.aligned:]...)
	le.PutUint32(b, uint32(len(b)-4))
	p, err := metadata(b, len(e.body))
	if err != nil {
		return nil
	}
	return &entry{target: t, key: key, meta: b, info: p, simple: e.simple, body: e.body, shape: frames, newSize: true}
}

func (e *entry) group() string {
	return string(e.key[:e.digits]) + "#" + string(e.key[e.digits+len(strconv.Itoa(e.edge)):])
}
func (e *entry) version() string {
	_, v, _ := strings.Cut(string(e.key), "?v=")
	return v
}

func (s *snapshot) scanSimple(root *os.Root, names []string, want, added map[string]bool) error {
	s.seeds = map[string]*entry{}
	for _, name := range names {
		if !simplePattern.MatchString(name) {
			continue
		}
		s.Scanned++
		f, err := openChecked(root, name, false)
		if err != nil {
			s.Locked++
			continue
		}
		k, e := simpleKey(f)
		t, ok := parseKey(k)
		if e != nil || !ok || (!want[t.slot] && (!t.canExtend || s.seeds[hostFor(k)] != nil)) {
			f.Close()
			continue
		}
		if want[t.slot] {
			s.Recognized++
		}
		b, e := readAtMost(f, maxEntry)
		f.Close()
		if e != nil {
			s.Skipped++
			continue
		}
		c, e := simpleEntry(b, name)
		if e != nil || !bytes.Equal(c.key, k) {
			s.Skipped++
			continue
		}
		if !added[c.id()] && c.canExtend && c.info.seedable && c.matchedDigest && slices.Contains(widths, c.edge) && s.seeds[hostFor(k)] == nil {
			s.seeds[hostFor(k)] = c
		}
		if !want[t.slot] {
			continue
		}
		if err := s.add(c); err != nil {
			return err
		}
	}
	return nil
}
