// The Windows block layout interleaves many independent resources. Only
// replace the existing, uniquely owned, exact-length PNG byte range. Never
// write to the index, allocation bitmap, entry descriptors, HTTP headers,
// rankings or an adjacent image. Unknown or busy layouts fail closed.
package main

import (
	"bytes"
	"fmt"
	"os"
	"regexp"
)

var blockName = regexp.MustCompile(`^(?:index|data_[0-9]{1,3}|f_[0-9a-f]{6,7})$`)

const (
	indexMagic = 0xC103CAC3
	blockMagic = 0xC104CAC3
	indexStart = 368
	blockStart = 8192
)

type span struct {
	file string
	pos  int64
	n    int
}
type blockRef struct {
	indexSHA, descSHA            string
	descriptor, headers, payload uint32
	location                     span
}
type blockAccess struct {
	dir     *os.Root
	files   map[string]*os.File
	headers map[string][]byte
}

func newAccess(r *os.Root) *blockAccess {
	return &blockAccess{r, map[string]*os.File{}, map[string][]byte{}}
}
func (a *blockAccess) close() {
	for _, f := range a.files {
		f.Close()
	}
	a.files = map[string]*os.File{}
}
func (a *blockAccess) file(name string) (*os.File, error) {
	if f := a.files[name]; f != nil {
		return f, nil
	}
	f, e := openChecked(a.dir, name, false)
	if e != nil {
		return nil, e
	}
	a.files[name] = f
	return f, nil
}
func indexData(b []byte) (int, error) {
	if len(b) < indexStart || le.Uint32(b) != indexMagic || le.Uint32(b[4:]) != 0x30000 {
		return 0, errLayout
	}
	if le.Uint32(b[32:]) != 0 || le.Uint32(b[56:]) != 0 || le.Uint32(b[328:]) != 0 || le.Uint32(b[332:]) != 0 {
		return 0, errClose
	}
	n := int(le.Uint32(b[28:]))
	if n == 0 {
		n = 65536
	}
	if n < 1024 || n > 4194304 || n&(n-1) != 0 || len(b) != indexStart+4*n {
		return 0, errLayout
	}
	return n, nil
}
func (a *blockAccess) index() ([]byte, int, error) {
	f, e := a.file("index")
	if e != nil {
		return nil, 0, e
	}
	b, e := readAtMost(f, indexStart+4194304*4)
	if e != nil {
		return nil, 0, errLayout
	}
	n, e := indexData(b)
	return b, n, e
}
func spanAddress(addr uint32, length int) (span, error) {
	if addr>>31 == 0 || length <= 0 || length > maxPayload {
		return span{}, errCache
	}
	kind := (addr >> 28) & 7
	if kind == 0 {
		if addr == 0x80000000 {
			return span{}, errCache
		}
		return span{fmt.Sprintf("f_%06x", addr&0x0fffffff), 0, length}, nil
	}
	if kind < 2 || kind > 4 || addr&0x0c000000 != 0 {
		return span{}, errCache
	}
	size := 256 << (2 * (kind - 2))
	count := int((addr>>24)&3) + 1
	num := int((addr >> 16) & 255)
	block := int(addr & 65535)
	if num == 0 || num < 4 && num != int(kind-1) || length > count*size || block+count > 64896 {
		return span{}, errCache
	}
	return span{fmt.Sprintf("data_%d", num), int64(blockStart + block*size), length}, nil
}
func (a *blockAccess) check(addr uint32, n int) (span, error) {
	s, e := spanAddress(addr, n)
	if e != nil {
		return s, e
	}
	if s.pos == 0 {
		return s, nil
	}
	h := a.headers[s.file]
	if h == nil {
		f, e := a.file(s.file)
		if e != nil {
			return s, e
		}
		h = make([]byte, blockStart)
		if _, e = f.ReadAt(h, 0); e != nil || le.Uint32(h) != blockMagic || le.Uint32(h[4:]) != 0x20000 || int(le.Uint16(h[8:])) != int(addr>>16&255) || le.Uint32(h[56:]) != 0 {
			return s, errCache
		}
		a.headers[s.file] = h
	}
	size := 256 << (2 * ((addr >> 28 & 7) - 2))
	count := int((addr>>24)&3) + 1
	first := int(addr & 65535)
	if int(le.Uint32(h[12:])) != size || int(le.Uint32(h[20:])) < first+count || int(le.Uint32(h[20:])) > 64896 {
		return s, errCache
	}
	for i := first; i < first+count; i++ {
		if (h[80+i/8] & (1 << uint(i%8))) == 0 {
			return s, errCache
		}
	}
	return s, nil
}
func (a *blockAccess) read(addr uint32, n int) ([]byte, error) {
	loc, e := a.check(addr, n)
	if e != nil {
		return nil, e
	}
	var f *os.File
	if loc.pos == 0 {
		f, e = openChecked(a.dir, loc.file, false)
		if e != nil {
			return nil, e
		}
		defer f.Close()
		st, e := f.Stat()
		if e != nil || st.Size() != int64(n) {
			return nil, errCache
		}
	} else {
		f, e = a.file(loc.file)
		if e != nil {
			return nil, e
		}
	}
	buf := make([]byte, n)
	if _, e = f.ReadAt(buf, loc.pos); e != nil {
		return nil, errCache
	}
	return buf, nil
}
func (a *blockAccess) descriptor(address uint32) ([]byte, error) {
	if address>>28 != 0xa {
		return nil, errLayout
	}
	b, e := a.read(address, 256*(int(address>>24&3)+1))
	if e != nil {
		return nil, e
	}
	check := le.Uint32(b[92:])
	if check != 0 && cacheHash(b[:92]) != check {
		return nil, errLayout
	}
	return b, nil
}
func descriptorKey(b []byte) ([]byte, bool) {
	n := int(le.Uint32(b[32:]))
	if le.Uint32(b[20:]) != 0 || le.Uint32(b[36:]) != 0 || le.Uint32(b[72:]) != 0 || n <= 0 || n+96 >= len(b) || b[96+n] != 0 {
		return nil, false
	}
	key := b[96 : 96+n]
	if le.Uint32(b) != cacheHash(key) {
		return nil, false
	}
	return key, true
}

// Track individual physical allocation units including unused bytes in a
// multi-block range. Duplicate ownership disqualifies the entire image.
func units(addr uint32, visit func(uint32)) {
	if addr == 0 {
		return
	}
	if addr>>28 == 8 {
		visit(addr)
		return
	}
	if addr>>28 < 10 || addr>>28 > 12 {
		return
	}
	for i := uint32(0); i <= addr>>24&3; i++ {
		visit((addr & 0xffffff) + i)
	}
}
func (s *snapshot) scanBlocks(root *os.Root, want map[string]bool) error {
	a := newAccess(root)
	defer a.close()
	index, n, e := a.index()
	if e != nil {
		return e
	}
	fingerprint := sha(index)
	type candidate struct {
		desc []byte
		addr uint32
		key  []byte
	}
	list := []candidate{}
	refs := map[uint32]int{}
	seen := map[uint32]bool{}
	record := func(addr uint32) { units(addr, func(id uint32) { refs[id]++ }) }
	for bucket := 0; bucket < n; bucket++ {
		addr := le.Uint32(index[indexStart+4*bucket:])
		for depth := 0; addr != 0; depth++ {
			if depth > 1024 || len(seen) > 400000 || seen[addr] {
				return errLayout
			}
			seen[addr] = true
			record(addr)
			d, e := a.descriptor(addr)
			if e != nil {
				return e
			}
			if int(le.Uint32(d))&(n-1) != bucket {
				return errLayout
			}
			record(le.Uint32(d[36:]))
			for pos := 56; pos < 72; pos += 4 {
				record(le.Uint32(d[pos:]))
			}
			s.Scanned++
			if key, ok := descriptorKey(d); ok {
				if t, ok := parseKey(key); ok && want[t.slot] {
					s.Recognized++
					if len(list) > 12000 {
						return errLimit
					}
					list = append(list, candidate{d, addr, key})
				}
			}
			addr = le.Uint32(d[4:])
		}
	}
	record(le.Uint32(index[24:]))
	for _, c := range list {
		d := c.desc
		m, b := le.Uint32(d[56:]), le.Uint32(d[60:])
		mlen, blen := int(le.Uint32(d[40:])), int(le.Uint32(d[44:]))
		unique := true
		for _, addr := range []uint32{c.addr, m, b} {
			units(addr, func(id uint32) {
				if refs[id] != 1 {
					unique = false
				}
			})
		}
		if !unique || mlen < 40 || mlen > 256000 || blen < 20 || blen > maxPayload || le.Uint32(d[48:]) != 0 || le.Uint32(d[52:]) != 0 {
			s.Skipped++
			continue
		}
		loc, e := a.check(b, blen)
		if e != nil {
			s.Skipped++
			continue
		}
		meta, e := a.read(m, mlen)
		if e != nil {
			s.Skipped++
			continue
		}
		body, e := a.read(b, blen)
		if e != nil {
			s.Skipped++
			continue
		}
		item, e := checkedEntry(c.key, body, meta)
		if e != nil {
			s.Skipped++
			continue
		}
		item.block = &blockRef{fingerprint, sha(d), c.addr, m, b, loc}
		if err := s.add(item); err != nil {
			return err
		}
	}
	final, _, e := a.index()
	if e != nil || sha(final) != fingerprint {
		return errChanged
	}
	return nil
}
func blockReplace(root *os.Root, old *entry, body []byte) error {
	r := old.block
	if r == nil || len(body) != len(old.body) {
		return errCache
	}
	after, err := checkedEntry(old.key, body, old.meta)
	if err != nil || after.shape != old.shape {
		return errCache
	}
	a := newAccess(root)
	defer a.close()
	index, _, e := a.index()
	if e != nil || sha(index) != r.indexSHA {
		return errChanged
	}
	d, e := a.descriptor(r.descriptor)
	if e != nil || sha(d) != r.descSHA {
		return errChanged
	}
	key, ok := descriptorKey(d)
	if !ok || !bytes.Equal(key, old.key) || le.Uint32(d[56:]) != r.headers || le.Uint32(d[60:]) != r.payload {
		return errChanged
	}
	h, e := a.read(r.headers, len(old.meta))
	if e != nil || !bytes.Equal(h, old.meta) {
		return errChanged
	}
	loc, e := a.check(r.payload, len(old.body))
	if e != nil || loc != r.location {
		return errChanged
	}
	// A payload may share its file with a descriptor or response header.
	// Release that read handle before requesting exclusive access to its bytes.
	if previous := a.files[loc.file]; previous != nil {
		previous.Close()
		delete(a.files, loc.file)
	}
	f, e := openChecked(root, loc.file, true)
	if e != nil {
		return e
	}
	defer f.Close()
	if loc.pos == 0 {
		st, e := f.Stat()
		if e != nil || st.Size() != int64(loc.n) {
			return errChanged
		}
	} else {
		header := make([]byte, blockStart)
		if _, e = f.ReadAt(header, 0); e != nil || !bytes.Equal(header, a.headers[loc.file]) {
			return errChanged
		}
	}
	check := make([]byte, loc.n)
	equals := func(expected []byte) bool {
		_, e := f.ReadAt(check, loc.pos)
		return e == nil && bytes.Equal(check, expected)
	}
	if !equals(old.body) {
		return errChanged
	}
	if _, e = f.WriteAt(body, loc.pos); e != nil || f.Sync() != nil || !equals(body) {
		_, rollback := f.WriteAt(old.body, loc.pos)
		if rollback != nil || f.Sync() != nil || !equals(old.body) {
			return fmt.Errorf("Failed to restore an emoji after a disk error. Original saved locally. %w", errBusy)
		}
		return errBusy
	}
	return nil
}
