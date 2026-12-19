//go:build windows

package main

import (
	"errors"
	"golang.org/x/sys/windows"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unsafe"
)

// Deny concurrent access during the exact-span write. The caller also checks
// the version, source, ownership, current bytes and the Teams process list.
func guardedFile(root *os.Root, name string, write bool) (*os.File, error) {
	if !write {
		return root.Open(name)
	}
	path := filepath.Join(root.Name(), name)
	p, e := windows.UTF16PtrFromString(path)
	if e != nil {
		return nil, e
	}
	h, e := windows.CreateFile(p, windows.GENERIC_READ|windows.GENERIC_WRITE, 0, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT|windows.FILE_ATTRIBUTE_NORMAL, 0)
	if e != nil {
		return nil, e
	}
	return os.NewFile(uintptr(h), path), nil
}
func soloFile(f *os.File) bool {
	var info windows.ByHandleFileInformation
	return windows.GetFileInformationByHandle(windows.Handle(f.Fd()), &info) == nil && info.NumberOfLinks == 1 && info.FileAttributes&windows.FILE_ATTRIBUTE_REPARSE_POINT == 0
}

// A process snapshot is used only to check whether packaged Teams is running.
// Do not read process memory, window titles or command lines.
type teamWatch struct {
	children map[uint32]bool
	lastSeen time.Time
}

func (w *teamWatch) stopped() bool {
	h, e := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if e != nil {
		return false
	}
	defer windows.CloseHandle(h)
	var v windows.ProcessEntry32
	v.Size = uint32(unsafe.Sizeof(v))
	parents := map[uint32]bool{}
	web := map[uint32]uint32{}
	for e = windows.Process32First(h, &v); e == nil; e = windows.Process32Next(h, &v) {
		switch strings.ToLower(windows.UTF16ToString(v.ExeFile[:])) {
		case "ms-teams.exe", "msteams.exe", "teams.exe", "ms-teamsupdate.exe", "ms-teams_autostarter.exe":
			parents[v.ProcessID] = true
		case "msedgewebview2.exe":
			web[v.ProcessID] = v.ParentProcessID
		}
	}
	if !errors.Is(e, windows.ERROR_NO_MORE_FILES) {
		return false
	}
	for pid := range w.children {
		if _, ok := web[pid]; ok {
			parents[pid] = true
		}
	}
	w.children = map[uint32]bool{}
	for n := 0; n < 16; n++ {
		added := false
		for pid, ppid := range web {
			if parents[ppid] && !parents[pid] {
				parents[pid] = true
				added = true
			}
			if parents[pid] {
				w.children[pid] = true
			}
		}
		if !added {
			break
		}
	}
	if len(parents) > 0 {
		w.lastSeen = time.Now()
		return false
	}
	return time.Since(w.lastSeen) > 3*time.Second
}
