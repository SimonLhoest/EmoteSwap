// Shared format with EmoteSwap for macOS. This client has no signing or
// publishing capability. The approved directory is opened for reads only.
package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	sharedUI "emoteswap.local/ui"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

var assets = sharedUI.Files

type Slot struct {
	Version   string         `json:"version"`
	Title     string         `json:"title"`
	Character string         `json:"character"`
	Positions map[string]int `json:"positions"`
	Frames    int            `json:"frames"`
	Shared    bool           `json:"shared"`
}

var catalog map[string]Slot
var ordered []string

func init() {
	data, err := assets.ReadFile("assets/slots.json")
	if err != nil || json.Unmarshal(data, &catalog) != nil || len(catalog) < 1600 {
		panic("Missing local emoji catalogue")
	}
	position := map[string]int{}
	for k, s := range catalog {
		ordered = append(ordered, k)
		position[k] = 1 << 30
		for _, p := range s.Positions {
			position[k] = min(position[k], p)
		}
	}
	sort.Slice(ordered, func(i, j int) bool { return position[ordered[i]] < position[ordered[j]] })
}

var goodName = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,69}$`)
var goodHash = regexp.MustCompile(`^[0-9a-f]{64}$`)
var goodUUID = regexp.MustCompile(`^[A-F0-9]{8}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{12}$`)

func slotOK(k string) bool { _, found := catalog[k]; return found && goodName.MatchString(k) }
func sha(b []byte) string  { h := sha256.Sum256(b); return hex.EncodeToString(h[:]) }
func guid() string {
	var a [16]byte
	rand.Read(a[:])
	a[6] = (a[6] & 15) | 64
	a[8] = (a[8] & 63) | 128
	return fmt.Sprintf("%X-%X-%X-%X-%X", a[0:4], a[4:6], a[6:8], a[8:10], a[10:16])
}
func code(pub []byte) string {
	s := strings.ToUpper(sha(pub)[:32])
	parts := []string{}
	for i := 0; i < len(s); i += 4 {
		parts = append(parts, s[i:i+4])
	}
	return strings.Join(parts, "-")
}

const marker = "EmoteSwap.library.json"
const inMarker = "EmoteSwap.suggestions.json"
const maxArt = 12000000

var invalidRelease = errors.New("Cannot verify this approved library. Select the synced folder with EmoteSwap.library.json and check the publisher code.")
var waiting = errors.New("Waiting for all the approved files. Check OneDrive sync. The last verified set stays in place.")
var wrongInbox = errors.New("Choose the separate suggestions folder signed for this library. Check OneDrive sync if the file is missing.")
var changedRelease = errors.New("A shared assignment changed. Review the latest version before submitting.")

type Header struct {
	Schema    int    `json:"schema"`
	UUID      string `json:"uuid"`
	Signer    []byte `json:"signer"`
	Body      []byte `json:"body"`
	Signature []byte `json:"signature"`
}
type Ref struct {
	Number int    `json:"number"`
	Hash   string `json:"hash"`
}

func (r Ref) filename(slot string) string {
	return fmt.Sprintf("emoji.%s.%d.%s.json", slot, r.Number, r.Hash)
}

type Approved struct {
	Format     string         `json:"format"`
	Library    string         `json:"library"`
	Generation int            `json:"generation"`
	Slots      map[string]Ref `json:"slots"`
}
type Record struct {
	webp     []byte // Only from the verified GitHub cache, never a folder record.
	Schema   int    `json:"schema"`
	Library  string `json:"library"`
	Slot     string `json:"slot"`
	Revision int    `json:"revision"`
	Kind     string `json:"kind"`
	Alias    string `json:"alias"`
	Animate  bool   `json:"animate"`
	PNG      []byte `json:"png"`
	Motion   []byte `json:"motionPNG,omitempty"`
}

func (r *Record) image() []byte {
	if len(r.webp) > 0 {
		return r.webp
	}
	if r.Animate && len(r.Motion) > 0 {
		return r.Motion
	}
	return r.PNG
}

type Library struct {
	Approved
	Signer []byte
	Hash   string
	Images map[string]*Record
}
type Pin struct {
	Library    string
	Signer     []byte
	Generation int
	Hash       string
}

func (l *Library) pin() Pin { return Pin{l.Library, l.Signer, l.Generation, l.Hash} }
func (p Pin) accept(l *Library) bool {
	return l != nil && p.Library == l.Library && bytes.Equal(p.Signer, l.Signer) && (l.Generation > p.Generation || (p.Generation == l.Generation && p.Hash == l.Hash))
}
func parseHeader(raw []byte) (*Library, error) {
	var h Header
	var a Approved
	if len(raw) > 1000000 || json.Unmarshal(raw, &h) != nil || h.Schema != 2 || !goodUUID.MatchString(h.UUID) || len(h.Signer) != 32 || !ed25519.Verify(h.Signer, h.Body, h.Signature) || json.Unmarshal(h.Body, &a) != nil || a.Library != h.UUID || a.Format != "EmoteSwap/library/2" || a.Generation < 1 || a.Generation > 999999999 || a.Slots == nil || len(a.Slots) > 3000 {
		return nil, invalidRelease
	}
	for k, ref := range a.Slots {
		if !slotOK(k) || ref.Number < 1 || ref.Number > 999999999 || !goodHash.MatchString(ref.Hash) {
			return nil, invalidRelease
		}
	}
	return &Library{a, h.Signer, sha(h.Body), map[string]*Record{}}, nil
}
func directory(path string) (*os.Root, error) {
	if !filepath.IsAbs(path) {
		return nil, errors.New("Choose a local synced directory.")
	}
	st, err := os.Lstat(path)
	if err != nil || !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
		return nil, errors.New("Folder unavailable. Choose the synced folder again.")
	}
	return os.OpenRoot(path)
}
func separate(a, b string) bool {
	if !filepath.IsAbs(a) || !filepath.IsAbs(b) {
		return false
	}
	realA, ea := filepath.EvalSymlinks(a)
	realB, eb := filepath.EvalSymlinks(b)
	if ea != nil || eb != nil {
		return false
	}
	A := strings.ToLower(filepath.Clean(realA)) + string(os.PathSeparator)
	B := strings.ToLower(filepath.Clean(realB)) + string(os.PathSeparator)
	return !strings.HasPrefix(A, B) && !strings.HasPrefix(B, A)
}
func safeRead(root *os.Root, name string, limit int64) ([]byte, error) {
	st, e := root.Lstat(name)
	if e != nil || !st.Mode().IsRegular() || st.Size() <= 0 || st.Size() > limit {
		return nil, waiting
	}
	f, e := root.Open(name)
	if e != nil {
		return nil, waiting
	}
	defer f.Close()
	stat, e := f.Stat()
	if e != nil || !os.SameFile(st, stat) {
		return nil, waiting
	}
	data, e := io.ReadAll(io.LimitReader(f, limit+1))
	if e != nil || int64(len(data)) != st.Size() {
		return nil, waiting
	}
	return data, nil
}
func getHeader(root *os.Root) (*Library, []byte, error) {
	d, e := safeRead(root, marker, 1000000)
	if e != nil {
		return nil, nil, invalidRelease
	}
	l, e := parseHeader(d)
	return l, d, e
}
func sameHeader(root *os.Root, l *Library) error {
	now, _, e := getHeader(root)
	if e != nil {
		return e
	}
	if !l.pin().accept(now) || l.Hash != now.Hash {
		return changedRelease
	}
	return nil
}

// Local state, and only local state, is replaced with a checked temporary file.
func atomicFile(path string, b []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), ".es23-")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(b)
	if err == nil {
		err = tmp.Sync()
	}
	cerr := tmp.Close()
	if err != nil {
		return err
	}
	if cerr != nil {
		return cerr
	}
	return os.Rename(tmp.Name(), path)
}
func validateRecord(r *Record, library, slot string, n int) error {
	if r.Schema != 1 || r.Library != library || !slotOK(slot) || r.Slot != slot || r.Revision != n || !goodName.MatchString(r.Alias) || r.Kind != "artwork" || len(r.PNG) > 8000000 || len(r.Motion) > 8000000 {
		return invalidRelease
	}
	base, err := checkArt(r.PNG, 160, 72)
	if err != nil || (!r.Animate && len(base) > 1) {
		return invalidRelease
	}
	if len(r.Motion) > 0 {
		if !r.Animate || len(base) != 72 {
			return invalidRelease
		}
		movie, err := checkArt(r.Motion, 0, 300)
		if err != nil || len(movie) < 73 || absInt(sumMS(movie)-sumMS(base)) >= 100 {
			return invalidRelease
		}
	}
	return nil
}

// Stage a complete signed release. Incoming files are hashed, decoded and
// verified before the current set changes. The saved copy survives offline use.
func loadLibrary(path string, pin Pin, prev *Library, snapshot string) (*Library, error) {
	root, e := directory(path)
	if e != nil {
		return nil, e
	}
	defer root.Close()
	l, raw, e := getHeader(root)
	if e != nil {
		return nil, e
	}
	if !pin.accept(l) || (prev != nil && !prev.pin().accept(l)) {
		return nil, invalidRelease
	}
	if prev != nil && l.Hash == prev.Hash {
		return prev, nil
	}
	var total int64
	for slot, ref := range l.Slots {
		info, e := root.Lstat(ref.filename(slot))
		if e != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > maxArt {
			return nil, waiting
		}
		total += info.Size()
		if total > 400000000 {
			return nil, errors.New("This library exceeds the 400 MB desktop limit.")
		}
	}
	if snapshot != "" {
		if err := os.MkdirAll(snapshot, 0700); err != nil {
			return nil, err
		}
	}
	aliases := map[string]bool{}
	for slot, ref := range l.Slots {
		filename := ref.filename(slot)
		data, e := safeRead(root, filename, maxArt)
		if e != nil || sha(data) != ref.Hash {
			return nil, waiting
		}
		rec := &Record{}
		if prev != nil && prev.Slots[slot] == ref && prev.Images[slot] != nil {
			rec = prev.Images[slot]
		} else {
			if json.Unmarshal(data, rec) != nil || validateRecord(rec, l.Library, slot, ref.Number) != nil {
				return nil, invalidRelease
			}
		}
		if aliases[rec.Alias] {
			return nil, invalidRelease
		}
		aliases[rec.Alias] = true
		if snapshot != "" {
			if e := atomicFile(filepath.Join(snapshot, filename), data); e != nil {
				return nil, e
			}
		}
		l.Images[slot] = rec
	}
	if e := sameHeader(root, l); e != nil {
		return nil, e
	}
	if snapshot != "" {
		if e := atomicFile(filepath.Join(snapshot, marker), raw); e != nil {
			return nil, e
		}
	}
	return l, nil
}

type inboxSig struct {
	Body      []byte `json:"body"`
	Signature []byte `json:"signature"`
}

func checkInbox(inbox *os.Root, l *Library) error {
	if l == nil {
		return wrongInbox
	}
	if _, e := inbox.Lstat(marker); !os.IsNotExist(e) {
		return wrongInbox
	}
	var signed inboxSig
	var doc struct{ Library, Format string }
	d, e := safeRead(inbox, inMarker, 4096)
	if e != nil || json.Unmarshal(d, &signed) != nil || len(l.Signer) != 32 || !ed25519.Verify(l.Signer, signed.Body, signed.Signature) || json.Unmarshal(signed.Body, &doc) != nil || doc.Library != l.Library || doc.Format != "EmoteSwap/suggestions/1" {
		return wrongInbox
	}
	return nil
}
func openInbox(approved, path string, l *Library) (*os.Root, error) {
	if !separate(approved, path) {
		return nil, errors.New("Pick two separate synced folders. Do not nest them.")
	}
	f, e := directory(path)
	if e != nil {
		return nil, wrongInbox
	}
	if e := checkInbox(f, l); e != nil {
		f.Close()
		return nil, e
	}
	return f, nil
}

type Suggestion struct {
	Schema      int     `json:"schema"`
	ID          string  `json:"id"`
	Library     string  `json:"library"`
	Publisher   []byte  `json:"publisher"`
	Kind        string  `json:"kind"`
	Slot        string  `json:"slot"`
	Before      string  `json:"before,omitempty"`
	Destination string  `json:"destination,omitempty"`
	OtherBefore string  `json:"otherBefore,omitempty"`
	Alias       string  `json:"alias,omitempty"`
	Image       *Record `json:"image,omitempty"`
}

func (l *Library) proposal(kind, slot, dest, alias string, art *Record) (Suggestion, error) {
	p := Suggestion{Schema: 1, ID: guid(), Library: l.Library, Publisher: l.Signer, Kind: kind, Slot: slot, Before: l.Slots[slot].Hash}
	if !slotOK(slot) {
		return p, errors.New("Pick a standard emoji.")
	}
	if kind != "artwork" && p.Before == "" {
		return p, changedRelease
	}
	switch kind {
	case "artwork", "rename":
		alias = strings.ToLower(strings.TrimSpace(alias))
		if !goodName.MatchString(alias) {
			return p, errors.New("Use up to 70 letters, numbers, underscores or hyphens. Start with a letter or number.")
		}
		for k, r := range l.Images {
			if r.Alias == alias && k != slot {
				return p, errors.New("That name is already used.")
			}
		}
		if kind == "rename" {
			p.Alias = alias
		} else {
			if art == nil {
				return p, errors.New("Choose an image first.")
			}
			cp := *art
			cp.Alias = alias
			cp.Slot = slot
			cp.Revision = 1
			cp.Library = l.Library
			if validateRecord(&cp, l.Library, slot, 1) != nil {
				return p, errors.New("Cannot prepare the image. Choose a shorter animation or a smaller image.")
			}
			p.Image = &cp
		}
	case "move":
		if !slotOK(dest) || dest == slot {
			return p, errors.New("Choose a different destination.")
		}
		p.Destination = dest
		p.OtherBefore = l.Slots[dest].Hash
	case "remove":
	default:
		return p, errors.New("Unknown suggestion.")
	}
	return p, nil
}
func submit(approved, folder string, l *Library, p Suggestion) error {
	if !goodUUID.MatchString(p.ID) || p.Library != l.Library || !bytes.Equal(p.Publisher, l.Signer) {
		return changedRelease
	}
	lib, e := directory(approved)
	if e != nil {
		return e
	}
	defer lib.Close()
	if e = sameHeader(lib, l); e != nil {
		return e
	}
	dest, e := openInbox(approved, folder, l)
	if e != nil {
		return e
	}
	defer dest.Close()
	b, e := json.Marshal(p)
	if e != nil || len(b) > 12100000 {
		return errors.New("Suggestion is too large. Choose a smaller image.")
	}
	name := "suggestion." + p.ID + "." + sha(b) + ".json"
	tmp := ".es-" + guid() + ".tmp"
	f, e := dest.OpenFile(tmp, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if e != nil {
		return errors.New("Cannot write to Suggestions. Confirm Can edit on that folder and check OneDrive.")
	}
	defer dest.Remove(tmp)
	_, e = f.Write(b)
	if e == nil {
		e = f.Sync()
	}
	ce := f.Close()
	if ce != nil || e != nil {
		return errors.New("Could not finish the suggestion. Check the synced folder.")
	}
	if e = sameHeader(lib, l); e != nil {
		return e
	}
	if e = checkInbox(dest, l); e != nil {
		return e
	}
	if _, e := dest.Lstat(name); !os.IsNotExist(e) {
		return errors.New("This request already exists.")
	}
	if e = dest.Rename(tmp, name); e != nil {
		return errors.New("OneDrive could not save the suggestion.")
	}
	saved, e := safeRead(dest, name, 12100000)
	if e != nil || !bytes.Equal(saved, b) {
		return errors.New("Check OneDrive before submitting again.")
	}
	return nil
}
