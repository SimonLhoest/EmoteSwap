package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var errClose = errors.New("Quit Teams from its system tray icon, wait until Teams has stopped, then try again.")
var errLayout = errors.New("Teams cache unavailable or in an unrecognized format. Open the emoji picker in Teams, quit Teams completely, then scan again.")
var errChanged = errors.New("The cache changed or is in use. Quit Teams and scan again.")
var errBusy = errors.New("A Teams file is in use. Wait for Teams to finish closing, then scan again.")
var errLimit = errors.New("Scan stopped at the safety limit. No more entries will be changed.")

type snapshot struct {
	seeds                                map[string]*entry
	Layout                               string
	Scanned, Recognized, Skipped, Locked int
	entries                              []*entry
	bytes                                int
}

func (s *snapshot) add(e *entry) error {
	s.bytes += len(e.data()) + len(e.meta)
	if s.bytes > 512000000 || len(s.entries) >= 12000 {
		return errLimit
	}
	s.entries = append(s.entries, e)
	return nil
}
func readAtMost(f *os.File, limit int64) ([]byte, error) {
	st, err := f.Stat()
	if err != nil || st.Size() < 1 || st.Size() > limit {
		return nil, errCache
	}
	b := make([]byte, int(st.Size()))
	if _, e := f.ReadAt(b, 0); e != nil {
		return nil, errCache
	}
	return b, nil
}

// Restrict access to the packaged Teams profile, never another browser.
var profileName = regexp.MustCompile(`^(?:Default|WV2Profile_[A-Za-z0-9_-]{1,80})$`)

func privateDir(path string) bool {
	st, e := os.Lstat(path)
	if e != nil || !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
		return false
	}
	a, e := filepath.EvalSymlinks(path)
	return e == nil && strings.EqualFold(filepath.Clean(path), filepath.Clean(a))
}
func locateCache(local string) (string, error) {
	if !filepath.IsAbs(local) || !privateDir(local) {
		return "", errLayout
	}
	base := filepath.Join(local, "Packages", "MSTeams_8wekyb3d8bbwe", "LocalCache", "Microsoft", "MSTeams", "EBWebView")
	if !privateDir(base) {
		return "", errLayout
	}
	list, e := os.ReadDir(base)
	if e != nil {
		return "", errLayout
	}
	var fallback []string
	for _, d := range list {
		if !profileName.MatchString(d.Name()) || !d.IsDir() {
			continue
		}
		folder := filepath.Join(base, d.Name(), "Cache")
		dir := filepath.Join(folder, "Cache_Data")
		if _, err := os.Lstat(dir); os.IsNotExist(err) {
			if _, err := os.Lstat(filepath.Join(folder, "index")); err != nil {
				continue
			}
			dir = folder
		}
		if !privateDir(dir) {
			continue
		}
		if d.Name() == "WV2Profile_tfw" {
			return dir, nil
		}
		fallback = append(fallback, dir)
	}
	if len(fallback) == 1 {
		return fallback[0], nil
	}
	return "", errLayout
}
func openChecked(root *os.Root, name string, write bool) (*os.File, error) {
	if !simplePattern.MatchString(name) && !blockName.MatchString(name) {
		return nil, errCache
	}
	st, e := root.Lstat(name)
	if e != nil || !st.Mode().IsRegular() || st.Size() <= 0 {
		return nil, errCache
	}
	f, e := guardedFile(root, name, write)
	if e != nil {
		return nil, errBusy
	}
	s, e := f.Stat()
	if e != nil || !s.Mode().IsRegular() || !os.SameFile(st, s) || !soloFile(f) {
		f.Close()
		return nil, errCache
	}
	return f, nil
}
func inspect(root *os.Root, want map[string]bool) (snapshot, error) {
	return inspectCache(root, want, nil)
}
func inspectCache(root *os.Root, want map[string]bool, added map[string]bool) (snapshot, error) {
	var s snapshot
	dir, e := root.Open(".")
	if e != nil {
		return s, errLayout
	}
	defer dir.Close()
	names, err := dir.Readdirnames(300001)
	if (err != nil && err != io.EOF) || len(names) > 300000 {
		return s, errLayout
	}
	simple, block := false, false
	for _, name := range names {
		if simplePattern.MatchString(name) {
			simple = true
		}
		if name == "data_1" {
			block = true
		}
	}
	switch {
	case block && simple:
		return s, errors.New("More than one Teams cache format found. No changes made.")
	case block:
		s.Layout = "Block files"
		e = s.scanBlocks(root, want)
		return s, e
	case simple:
		s.Layout = "Simple files"
		e = s.scanSimple(root, names, want, added)
		return s, e
	default:
		return s, errLayout
	}
}
func writeNew(root *os.Root, name string, data []byte) error {
	if !simplePattern.MatchString(name) || !vacant(root, name) {
		return errChanged
	}
	f, e := root.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if e != nil {
		return errBusy
	}
	_, e = f.Write(data)
	if e == nil {
		e = f.Sync()
	}
	ce := f.Close()
	if e != nil || ce != nil {
		_ = root.Remove(name)
		return errBusy
	}
	return nil
}
func matchesFile(root *os.Root, name string, expected []byte) bool {
	f, e := openChecked(root, name, false)
	if e != nil {
		return false
	}
	defer f.Close()
	b, e := readAtMost(f, maxEntry)
	return e == nil && bytes.Equal(b, expected)
}
func changeSimple(root *os.Root, old *entry, replacement *entry) error {
	if old == nil && replacement == nil {
		return errCache
	}
	if old == nil {
		if !replacement.newSize || replacement.simple == nil {
			return errCache
		}
		name := simpleName(replacement.key)
		if e := writeNew(root, name, replacement.simple); e != nil {
			return e
		}
		if !matchesFile(root, name, replacement.simple) {
			return errChanged
		}
		return nil
	}
	name := simpleName(old.key)
	if old.simple == nil || !matchesFile(root, name, old.simple) {
		return errChanged
	}
	// Only remove a generated sibling with an exact saved receipt.
	if replacement == nil {
		return root.Remove(name)
	}
	if !bytes.Equal(old.key, replacement.key) || replacement.simple == nil || old.shape != replacement.shape {
		return errCache
	}
	temp := fmt.Sprintf(".emoteswap-%s.tmp", guid())
	f, e := root.OpenFile(temp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if e != nil {
		return errBusy
	}
	defer root.Remove(temp)
	_, e = f.Write(replacement.simple)
	if e == nil {
		e = f.Sync()
	}
	ce := f.Close()
	if e != nil || ce != nil {
		return errBusy
	}
	if !matchesFile(root, name, old.simple) {
		return errChanged
	}
	if e = root.Rename(temp, name); e != nil {
		return errBusy
	}
	if !matchesFile(root, name, replacement.simple) {
		return errChanged
	}
	return nil
}
