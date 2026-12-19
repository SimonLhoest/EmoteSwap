//go:build darwin || linux

// Host test harness only. There is no non-Windows executable for this client.
package main

import (
	"os"
	"syscall"
)

func guardedFile(root *os.Root, name string, write bool) (*os.File, error) {
	if !write {
		return root.Open(name)
	}
	f, e := root.OpenFile(name, os.O_RDWR, 0)
	if e != nil {
		return nil, e
	}
	if e = syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); e != nil {
		f.Close()
		return nil, e
	}
	return f, nil
}
func soloFile(f *os.File) bool {
	st, e := f.Stat()
	if e != nil {
		return false
	}
	v, ok := st.Sys().(*syscall.Stat_t)
	return ok && v.Nlink == 1
}
