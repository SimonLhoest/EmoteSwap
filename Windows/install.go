package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
)

// An install receipt points only to an original PNG, never a whole cache
// file, chat, URL, profile name, or response headers. Both its key and the
// currently installed image must match. The journal is written first.
const rendererVersion = 2

type receipt struct {
	Renderer                                             int
	Schema                                               int
	Slot, KeyHash, Installed, Original, Picture, Library string
	Edge, Strip                                          int
	Coding                                               string
	Added                                                bool
	Quality                                              renderInfo
}

func (p receipt) name() string { return p.KeyHash + "." + p.Installed + ".json" }

type archive struct {
	dir     string
	entries map[string]receipt
}

var receiptName = regexp.MustCompile(`^[0-9a-f]{64}\.[0-9a-f]{64}\.json$`)
var corruptArchive = errors.New("Could not verify a local backup. No further images changed. Keep your Originals folder for support.")

func openArchive(path string) (*archive, error) {
	a := &archive{path, map[string]receipt{}}
	err := os.MkdirAll(path, 0700)
	if err != nil || !privateDir(path) {
		return nil, corruptArchive
	}
	f, e := directory(path)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	list, e := f.Open(".")
	if e != nil {
		return nil, e
	}
	defer list.Close()
	names, e := list.Readdirnames(-1)
	if e != nil || len(names) > 120000 {
		return nil, corruptArchive
	}
	for _, name := range names {
		if !receiptName.MatchString(name) {
			continue
		}
		var p receipt
		raw, e := safeRead(f, name, 4096)
		if e != nil || json.Unmarshal(raw, &p) != nil || p.Schema != 1 || p.name() != name || !slotOK(p.Slot) || !goodUUID.MatchString(p.Library) || !goodHash.MatchString(p.Picture) || p.Added != (p.Original == "") || (!p.Added && !goodHash.MatchString(p.Original)) {
			return nil, corruptArchive
		}
		a.entries[name] = p
	}
	return a, nil
}
func (a *archive) find(c *entry) (*receipt, error) {
	p, ok := a.entries[c.id()+"."+sha(c.body)+".json"]
	if !ok {
		return nil, nil
	}
	if p.Slot != c.slot || p.Edge != c.edge || p.Strip != c.shape || p.Coding != c.info.coding || p.Added && c.block != nil {
		return nil, corruptArchive
	}
	return &p, nil
}
func (a *archive) original(r *receipt, c *entry) ([]byte, error) {
	if r == nil {
		return c.body, nil
	}
	if r.Added {
		return nil, nil
	}
	f, e := directory(a.dir)
	if e != nil {
		return nil, corruptArchive
	}
	defer f.Close()
	b, e := safeRead(f, r.Original+".pngdata", maxPayload)
	if e != nil || sha(b) != r.Original {
		return nil, corruptArchive
	}
	raw, e := unpack(b, c.info.coding)
	if e != nil || !c.info.matches(b, raw) {
		return nil, corruptArchive
	}
	if size, e := validateRaster(raw, c.target); e != nil || size != c.shape || c.block != nil && len(b) != len(c.body) {
		return nil, corruptArchive
	}
	return b, nil
}
func (a *archive) save(c *entry, orig []byte, library, picture string, quality renderInfo) error {
	p := receipt{Renderer: rendererVersion, Schema: 1, Slot: c.slot, KeyHash: c.id(), Installed: sha(c.body), Library: library, Picture: picture, Edge: c.edge, Strip: c.shape, Coding: c.info.coding, Added: len(orig) == 0, Quality: quality}
	if !p.Added {
		p.Original = sha(orig)
		path := filepath.Join(a.dir, p.Original+".pngdata")
		if _, e := os.Lstat(path); os.IsNotExist(e) {
			if e = atomicFile(path, orig); e != nil {
				return corruptArchive
			}
		}
		if _, e := a.original(&p, c); e != nil {
			return e
		}
	}
	if existing, ok := a.entries[p.name()]; ok && (p.Original != existing.Original || p.Slot != existing.Slot || p.Added != existing.Added) {
		return corruptArchive
	}
	b, e := json.Marshal(p)
	if e != nil {
		return e
	}
	if e := atomicFile(filepath.Join(a.dir, p.name()), b); e != nil {
		return corruptArchive
	}
	a.entries[p.name()] = p
	return nil
}

type report struct {
	Layout                                                                                                                            string
	Scanned, Recognized, Matched, Available, Changed, Created, Restored, Current, Skipped, Locked, Motion, Still, Compact, Incomplete int
	Missing                                                                                                                           []string
	Coverage                                                                                                                          map[string]string
	Remaining                                                                                                                         map[string]int
}

func (r report) summary() string {
	return fmt.Sprintf("EmoteSwap 2.8.1 Windows beta\nLayout %s\nChecked %d entries, recognized %d public emoji images\nMatched %d of %d assignments\nChanged %d, created %d, restored %d, current %d\nMoving %d, still fallbacks %d, compact %d\nSkipped %d, locked %d, incomplete sizes %d", r.Layout, r.Scanned, r.Recognized, r.Matched, r.Available, r.Changed, r.Created, r.Restored, r.Current, r.Motion, r.Still, r.Compact, r.Skipped, r.Locked, r.Incomplete)
}
func (r *report) quality(q renderInfo) {
	if q.Motion {
		r.Motion++
	}
	if q.StillFallback {
		r.Still++
	}
	if q.Compact {
		r.Compact++
	}
}
func status(scan snapshot, a *archive, l *Library) (report, error) {
	r := report{Layout: scan.Layout, Scanned: scan.Scanned, Recognized: scan.Recognized, Skipped: scan.Skipped, Locked: scan.Locked, Coverage: map[string]string{}, Missing: []string{}}
	r.Remaining = map[string]int{}
	slots := map[string]map[int]bool{}
	type variant struct {
		slot, host string
		edge       int
		strip      bool
	}
	present := map[variant]bool{}
	hosts := map[string]bool{}
	for host := range scan.seeds {
		hosts[host] = true
	}
	// Compute the expected artwork hash once, even for large animated packs.
	hashes := map[string]string{}
	if l != nil {
		for slot, art := range l.Images {
			hashes[slot] = sha(art.image())
		}
	}
	for _, item := range scan.entries {
		p, e := a.find(item)
		if e != nil {
			return r, e
		}
		if l != nil && l.Images[item.slot] != nil && (p == nil || p.Library != l.Library || p.Picture != hashes[item.slot] || p.Renderer != rendererVersion) {
			r.Remaining[item.slot]++
		}
		if p != nil {
			r.Current++
			r.quality(p.Quality)
		}
		if !item.matchedDigest && p == nil {
			r.Skipped++
			continue
		}
		if slots[item.slot] == nil {
			slots[item.slot] = map[int]bool{}
		}
		slots[item.slot][item.edge] = true
		if item.simple != nil && item.canExtend {
			host := hostFor(item.key)
			present[variant{item.slot, host, item.edge, item.strip}] = true
		}
	}
	if l != nil {
		r.Available = len(l.Images)
		for _, k := range ordered {
			if l.Images[k] == nil {
				continue
			}
			set := slots[k]
			if len(set) > 0 {
				r.Matched++
			} else {
				r.Missing = append(r.Missing, k)
			}
			var sizes []string
			for _, width := range widths {
				if set[width] {
					sizes = append(sizes, strconv.Itoa(width))
				}
			}
			// A strip on one host cannot stand in for the square on the other.
			// Only expect prefill for public partitions with a verified seed.
			for host := range hosts {
				for _, width := range widths {
					if !present[variant{k, host, width, false}] {
						r.Remaining[k]++
					}
					if catalog[k].Frames > 1 && !present[variant{k, host, width, true}] {
						r.Remaining[k]++
					}
				}
			}
			if len(sizes) < len(widths) || r.Remaining[k] > 0 {
				r.Incomplete++
			}
			r.Coverage[k] = strings.Join(sizes, ", ")
		}
	}
	return r, nil
}

type installer struct {
	Layout    string
	Cache     string
	Originals string
	Stopped   func() bool
	Valid     func() error
	Progress  func(done, total int)
}

func (i installer) guard() error {
	if i.Stopped == nil || !i.Stopped() {
		return errClose
	}
	if i.Valid != nil {
		return i.Valid()
	}
	return nil
}
func (i installer) run(l *Library, mode string) (report, error) {
	if mode != "scan" && mode != "apply" && mode != "restore" || mode == "apply" && l == nil {
		return report{}, invalidRelease
	}
	if err := i.guard(); err != nil {
		return report{}, err
	}
	if !privateDir(i.Cache) {
		return report{}, errLayout
	}
	root, e := directory(i.Cache)
	if e != nil {
		return report{}, errLayout
	}
	defer root.Close()
	a, e := openArchive(i.Originals)
	if e != nil {
		return report{}, e
	}
	want := map[string]bool{}
	if l != nil {
		for k := range l.Images {
			want[k] = true
		}
	}
	for _, p := range a.entries {
		want[p.Slot] = true
	}
	added := map[string]bool{}
	for _, p := range a.entries {
		if p.Added {
			added[p.KeyHash] = true
		}
	}
	snap, e := inspectCache(root, want, added)
	if e != nil {
		return report{}, e
	}
	if i.Layout != "" && i.Layout != snap.Layout {
		return report{}, errors.New("The Teams cache layout changed. Scan again to review it.")
	}
	r, e := status(snap, a, l)
	if e != nil || mode == "scan" {
		return r, e
	}
	if e = i.guard(); e != nil {
		return r, e
	}
	grouped := map[string][]*entry{}
	for _, v := range snap.entries {
		grouped[v.slot] = append(grouped[v.slot], v)
	}
	// Bound peak memory by retaining decoded frames for one slot at a time.
	done := 0
	var verify = map[string]string{}
	for _, k := range ordered {
		cells := grouped[k]
		if len(cells) == 0 && (mode != "apply" || l.Images[k] == nil || len(snap.seeds) == 0) {
			continue
		}
		done++
		if i.Progress != nil {
			i.Progress(done, len(want))
		}
		if e = i.guard(); e != nil {
			return r, e
		}
		var art *Record
		if mode == "apply" {
			art = l.Images[k]
		}
		var job renderJob
		var artHash string
		if art != nil {
			artHash = sha(art.image())
		}
		getImage := func(c *entry, edge int) ([]byte, renderInfo, error) {
			if len(job.raw.Frames) == 0 {
				var x error
				job, x = prepare(art)
				if x != nil {
					return nil, renderInfo{}, x
				}
			}
			budget := 0
			if c.block != nil {
				budget = len(c.body)
			}
			return job.render(edge, c.shape, c.info.coding, budget)
		}
		sources := map[string]*entry{}
		for _, c := range cells {
			prev, e := a.find(c)
			if e != nil {
				return r, e
			}
			if art == nil && prev == nil {
				continue
			}
			if !c.matchedDigest && prev == nil {
				continue
			}
			if art != nil && c.simple != nil && c.canExtend && c.info.public && slices.Contains(widths, c.edge) && (prev == nil || !prev.Added) {
				template := string(c.key[:c.digits]) + "#" + string(c.key[c.digits+len(strconv.Itoa(c.edge)):])
				sources[template] = c
			}
			plan := c
			if art != nil && prev != nil {
				if prev.Added && c.canExtend && c.simple != nil {
					if seed := snap.seeds[hostFor(c.key)]; seed != nil && ((seed.info.variesByEncoding && !c.info.variesByEncoding) || (seed.info.publicOrigin && !c.info.publicOrigin)) {
						if fresh := seed.plan(k, c.shape, c.version()); fresh != nil && fresh.group() == c.group() {
							plan = fresh
						}
					}
				}
				if plan == c && prev.Picture == artHash && prev.Library == l.Library && prev.Renderer == rendererVersion {
					continue
				}
			}
			orig, e := a.original(prev, c)
			if e != nil {
				return r, e
			}
			var newCell *entry
			if art == nil {
				if !prev.Added {
					if c.simple != nil {
						newCell, e = c.compose(orig, c.edge)
					} else {
						next := *c
						next.body = orig
						newCell = &next
					}
					if e != nil {
						return r, corruptArchive
					}
				}
			} else {
				fresh, q, e := getImage(plan, c.edge)
				if e != nil {
					r.Skipped++
					continue
				}
				if bytes.Equal(fresh, c.body) && prev == nil {
					continue
				}
				if c.simple != nil {
					newCell, e = plan.compose(fresh, c.edge)
				} else {
					cp := *c
					cp.body = fresh
					newCell = &cp
				}
				if e != nil {
					r.Skipped++
					continue
				}
				// When the newly selected pixels equal the stock image, restore
				// directly. A stock payload must never count as a swap.
				if !bytes.Equal(fresh, orig) {
					if e = a.save(newCell, orig, l.Library, artHash, q); e != nil {
						return r, e
					}
				}
				if bytes.Equal(newCell.data(), c.data()) {
					if prev != nil && (prev.Renderer != rendererVersion || prev.Picture != artHash || prev.Library != l.Library) {
						verify[c.id()] = sha(c.body)
					}
					continue
				}
			}
			if e = i.guard(); e != nil {
				return r, e
			}
			if c.simple != nil {
				e = changeSimple(root, c, newCell)
			} else if newCell != nil {
				e = blockReplace(root, c, newCell.body)
			} else {
				e = errCache
			}
			if e != nil {
				return r, e
			}
			if newCell == nil {
				verify[c.id()] = ""
			} else {
				verify[c.id()] = sha(newCell.body)
			}
			if art != nil {
				r.Changed++
			} else {
				r.Restored++
			}
		}
		if art != nil {
			for host, seed := range snap.seeds {
				prev, err := a.find(seed)
				if err != nil {
					return r, err
				}
				if prev != nil && prev.Added {
					continue
				}
				tag := catalog[k].Version
				for _, cell := range cells {
					if cell.canExtend && hostFor(cell.key) == host {
						tag = cell.version()
						break
					}
				}
				for _, count := range []int{1, catalog[k].Frames} {
					plan := seed.plan(k, count, tag)
					if plan != nil {
						sources[plan.group()] = plan
					}
				}
			}
		}
		keys := make([]string, 0, len(sources))
		for key := range sources {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			c := sources[key]
			for _, edge := range widths {
				if edge == c.edge && !c.newSize {
					continue
				}
				nextKey := []byte(strings.Replace(key, "#", strconv.Itoa(edge), 1))
				if !vacant(root, simpleName(nextKey)) {
					continue
				}
				data, q, err := getImage(c, edge)
				if err != nil {
					r.Skipped++
					continue
				}
				dest, err := c.compose(data, edge)
				if err != nil || !bytes.Equal(dest.key, nextKey) {
					r.Skipped++
					continue
				}
				if err = a.save(dest, nil, l.Library, artHash, q); err != nil {
					return r, err
				}
				if err = i.guard(); err != nil {
					return r, err
				}
				if err = changeSimple(root, nil, dest); err != nil {
					return r, err
				}
				verify[dest.id()] = sha(dest.body)
				r.Created++
			}
		}
	}
	if len(verify) == 0 {
		return r, nil
	}
	if e = i.guard(); e != nil {
		return r, e
	}
	final, e := inspect(root, want)
	if e != nil {
		return r, e
	}
	actual := map[string]string{}
	for _, c := range final.entries {
		actual[c.id()] = sha(c.body)
	}
	for id, expected := range verify {
		if actual[id] != expected {
			return r, errChanged
		}
	}
	verified, e := status(final, a, l)
	if e != nil {
		return r, e
	}
	verified.Restored, verified.Created, verified.Changed = r.Restored, r.Created, r.Changed
	verified.Skipped += max(0, r.Skipped-snap.Skipped)
	return verified, nil
}
