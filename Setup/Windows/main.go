package main

import (
	"bytes"
	_ "embed"
	"errors"
	"fmt"
	"golang.org/x/sys/windows"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"syscall"
	"unsafe"
)

//go:embed EmoteSwap.exe
var payload []byte

//go:embed notices.txt
var notices []byte

func ptr(s string) *uint16 { return windows.StringToUTF16Ptr(s) }
func dialog(text string, style uintptr) bool {
	r, _, _ := windows.NewLazySystemDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(ptr(text))), uintptr(unsafe.Pointer(ptr("EmoteSwap Setup"))), style)
	return r == 1
}
func version(path string) (uint64, error) {
	info, e := os.Lstat(path)
	if e != nil {
		return 0, e
	}
	invalid := errors.New("Unrecognized application at " + path + ". No replacement made.")
	if !info.Mode().IsRegular() {
		return 0, invalid
	}
	n, e := windows.GetFileVersionInfoSize(path, nil)
	if e != nil || n == 0 || n > 4<<20 {
		return 0, invalid
	}
	data := make([]byte, n)
	base := unsafe.Pointer(&data[0])
	if windows.GetFileVersionInfo(path, 0, n, base) != nil {
		return 0, invalid
	}
	var name *uint16
	var size uint32
	if windows.VerQueryValue(base, `\StringFileInfo\040904b0\ProductName`, unsafe.Pointer(&name), &size) != nil || size < 2 || size > 64 || windows.UTF16ToString(unsafe.Slice(name, size)) != "EmoteSwap" {
		return 0, invalid
	}
	var fixed *[4]uint32
	if windows.VerQueryValue(base, `\`, unsafe.Pointer(&fixed), &size) != nil || size < 16 || fixed[0] != 0xfeef04bd {
		return 0, invalid
	}
	v := uint64(fixed[2])<<32 | uint64(fixed[3])
	runtime.KeepAlive(data)
	return v, nil
}

type object struct{ methods *[21]uintptr }

//go:uintptrescapes
func (o *object) call(i int, args ...uintptr) bool {
	r, _, _ := syscall.SyscallN(o.methods[i], append([]uintptr{uintptr(unsafe.Pointer(o))}, args...)...)
	runtime.KeepAlive(o)
	return int32(r) >= 0
}
func shortcut(path string) bool {
	programs, e := windows.KnownFolderPath(windows.FOLDERID_Programs, 0)
	if e != nil {
		return false
	}
	dest := filepath.Join(programs, "EmoteSwap.lnk")
	if _, e = os.Lstat(dest); !os.IsNotExist(e) {
		return e == nil
	}
	ole := windows.NewLazySystemDLL("ole32.dll")
	hr, _, _ := ole.NewProc("CoInitializeEx").Call(0, 2)
	if int32(hr) < 0 {
		return false
	}
	defer ole.NewProc("CoUninitialize").Call()
	cls, _ := windows.GUIDFromString("{00021401-0000-0000-C000-000000000046}")
	iid, _ := windows.GUIDFromString("{000214F9-0000-0000-C000-000000000046}")
	persist, _ := windows.GUIDFromString("{0000010b-0000-0000-C000-000000000046}")
	var link, file *object
	hr, _, _ = ole.NewProc("CoCreateInstance").Call(uintptr(unsafe.Pointer(&cls)), 0, 1, uintptr(unsafe.Pointer(&iid)), uintptr(unsafe.Pointer(&link)))
	if int32(hr) < 0 || link == nil {
		return false
	}
	defer link.call(2)
	target, out := ptr(path), ptr(dest)
	if !link.call(20, uintptr(unsafe.Pointer(target))) || !link.call(0, uintptr(unsafe.Pointer(&persist)), uintptr(unsafe.Pointer(&file))) || file == nil {
		return false
	}
	defer file.call(2)
	ok := file.call(6, uintptr(unsafe.Pointer(out)), 1)
	runtime.KeepAlive(target)
	runtime.KeepAlive(out)
	return ok
}
func replace(path string, body []byte, executable bool, expected uint64) error {
	tmp, e := os.CreateTemp(filepath.Dir(path), ".emoteswap-*"+filepath.Ext(path))
	if e != nil {
		return e
	}
	name := tmp.Name()
	defer os.Remove(name)
	_, e = tmp.Write(body)
	closed := tmp.Close()
	if e != nil {
		return e
	}
	if closed != nil {
		return closed
	}
	check, e := os.ReadFile(name)
	if e != nil || !bytes.Equal(body, check) {
		return errors.New("Installation file verification failed.")
	}
	if executable {
		next, e := version(name)
		if e != nil {
			return e
		}
		if next < expected {
			return errors.New("A newer version is already installed.")
		}
		if expected == 0 {
			return windows.MoveFile(ptr(name), ptr(path))
		}
		if old, e := version(path); e != nil || old != expected {
			return errors.New("The installed app changed. Please try again.")
		}
	}
	return windows.MoveFileEx(ptr(name), ptr(path), windows.MOVEFILE_REPLACE_EXISTING|windows.MOVEFILE_WRITE_THROUGH)
}
func install() error {
	base, e := windows.KnownFolderPath(windows.FOLDERID_LocalAppData, 0)
	if e != nil {
		return e
	}
	dir := filepath.Join(base, "Programs", "EmoteSwap")
	dest := filepath.Join(dir, "EmoteSwap.exe")
	old, e := version(dest)
	if e != nil && !os.IsNotExist(e) {
		return e
	}
	verb := "Install"
	if old != 0 {
		verb = "Update"
	}
	if !dialog(fmt.Sprintf("%s EmoteSwap 2.8.1 for this account?\n\n%s\n\nYour settings, approved library and backups stay in place. The app will guide new users through GitHub and Teams setup.", verb, dest), 0x41) {
		return nil
	}
	var lock windows.Handle
	for {
		lock, e = windows.CreateMutex(nil, false, ptr(`Local\EmoteSwap_Desktop_23`))
		if e == nil {
			break
		}
		if lock != 0 {
			windows.CloseHandle(lock)
		}
		if e != windows.ERROR_ALREADY_EXISTS {
			return e
		}
		if !dialog("Close EmoteSwap after any active task finishes. Then click OK to retry.", 0x31) {
			return nil
		}
	}
	defer func() {
		if lock != 0 {
			windows.CloseHandle(lock)
		}
	}()
	if e = os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	if e = replace(dest, payload, true, old); e != nil {
		return e
	}
	msg := "EmoteSwap is installed. Open it now?"
	if e = replace(filepath.Join(dir, "Third Party Notices.txt"), notices, false, 0); e != nil {
		msg += "\nCould not save the third-party notices."
	}
	if !shortcut(dest) {
		msg += "\nStart menu shortcut unavailable. Open " + dest
	}
	if dialog(msg, 0x41) {
		windows.CloseHandle(lock)
		lock = 0
		cmd := exec.Command(dest)
		cmd.Dir = dir
		return cmd.Start()
	}
	return nil
}
func main() {
	runtime.LockOSThread()
	if e := install(); e != nil {
		dialog(e.Error(), 0x10)
	}
}
