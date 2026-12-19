//go:build windows

package main

import (
	"encoding/json"

	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"time"
	"unsafe"

	"github.com/wailsapp/go-webview2/pkg/edge"
	"golang.org/x/sys/windows"
)

const (
	wmEvent = 0x8000 + 143
	wmCmd   = wmEvent + 1
)

var (
	ui            = windows.NewLazySystemDLL("user32.dll")
	kernel        = windows.NewLazySystemDLL("kernel32.dll")
	shell         = windows.NewLazySystemDLL("shell32.dll")
	ole           = windows.NewLazySystemDLL("ole32.dll")
	post          = ui.NewProc("PostMessageW")
	hwnd          uintptr
	pane          *edge.Chromium
	token         = guid()
	ready         bool
	busy          atomic.Bool
	exiting       atomic.Bool
	blocking      bool
	guiActions    = make(chan command, 128)
	workerActions = make(chan command, 128)
	events        = make(chan event, 256)
	lastStatus    *state
)

type windowClass struct {
	Size, Style                 uint32
	Callback                    uintptr
	Extra, WindowExtra          int32
	Module, Icon, Cursor, Brush uintptr
	Menu, Name                  *uint16
	SmallIcon                   uintptr
}
type winMessage struct {
	Window         uintptr
	Msg            uint32
	WParam, LParam uintptr
	Time           uint32
	X, Y           int32
	Private        uint32
}

func wstr(s string) *uint16 { v, _ := windows.UTF16PtrFromString(s); return v }
func message(s string) {
	ui.NewProc("MessageBoxW").Call(hwnd, uintptr(unsafe.Pointer(wstr(s))), uintptr(unsafe.Pointer(wstr("EmoteSwap"))), 0x40)
}
func pickFolder(label string) string {
	type browseInfo struct {
		Owner, Root     uintptr
		Display, Title  *uint16
		Flags           uint32
		Callback, Param uintptr
		Image           int32
	}
	display := make([]uint16, 32768)
	path := make([]uint16, 32768)
	opts := browseInfo{Owner: hwnd, Display: &display[0], Title: wstr(label), Flags: 0x01 | 0x10 | 0x40 | 0x200}
	ptr, _, _ := shell.NewProc("SHBrowseForFolderW").Call(uintptr(unsafe.Pointer(&opts)))
	runtime.KeepAlive(opts)
	if ptr == 0 {
		return ""
	}
	defer ole.NewProc("CoTaskMemFree").Call(ptr)
	ok, _, _ := shell.NewProc("SHGetPathFromIDListEx").Call(ptr, uintptr(unsafe.Pointer(&path[0])), uintptr(len(path)), 0)
	if ok == 0 {
		message("Choose a synced folder in File Explorer.")
		return ""
	}
	dir := windows.UTF16ToString(path)
	if len(dir) < 3 || dir[1] != ':' || !filepath.IsAbs(dir) {
		message("Choose a local synced folder on this PC.")
		return ""
	}
	return filepath.Clean(dir)
}

// Only explicit user actions write plain Unicode. Never read the clipboard.
func copyText(text string) bool {
	if text == "" || len(text) > 30000 {
		return false
	}
	u, e := windows.UTF16FromString(text)
	if e != nil {
		return false
	}
	size := uintptr(len(u) * 2)
	h, _, _ := kernel.NewProc("GlobalAlloc").Call(0x42, size)
	if h == 0 {
		return false
	}
	transferred := false
	defer func() {
		if !transferred {
			kernel.NewProc("GlobalFree").Call(h)
		}
	}()
	ptr, _, _ := kernel.NewProc("GlobalLock").Call(h)
	if ptr == 0 {
		return false
	}
	kernel.NewProc("RtlMoveMemory").Call(ptr, uintptr(unsafe.Pointer(&u[0])), size)
	runtime.KeepAlive(u)
	kernel.NewProc("GlobalUnlock").Call(h)
	open, _, _ := ui.NewProc("OpenClipboard").Call(hwnd)
	if open == 0 {
		return false
	}
	defer ui.NewProc("CloseClipboard").Call()
	if ok, _, _ := ui.NewProc("EmptyClipboard").Call(); ok == 0 {
		return false
	}
	got, _, _ := ui.NewProc("SetClipboardData").Call(13, h)
	transferred = got != 0
	return transferred
}
func send(e event) {
	if exiting.Load() {
		return
	}
	events <- e
	post.Call(hwnd, wmEvent, 0, 0)
}
func run(c *client) {
	c.releases = make(chan releaseResult, 1)
	period := 15 * time.Second
	timer := time.NewTicker(period)
	defer timer.Stop()
	started := false
	for {
		var cmd command
		select {
		case result := <-c.releases:
			if exiting.Load() {
				return
			}
			c.finishRelease(result)
			if c.conf.GitHub {
				c.publishView()
			}
			continue
		case cmd = <-workerActions:
		case <-timer.C:
			if !started || exiting.Load() {
				continue
			}
			cmd = command{Action: "tick"}
		}
		if exiting.Load() {
			return
		}
		busy.Store(true)
		if exiting.Load() {
			return
		}
		err := c.act(cmd)
		if cmd.Action == "open" {
			started = true
		}
		if err != nil {
			send(event{Type: "error", Text: userError(err), Bad: true})
		}
		switch cmd.Action {
		case "open", "tick":
			if err != nil {
				c.publishView()
			}
		case "images", "discard", "picture":
		default:
			c.publishView()
		}
		if cmd.Action != "images" && cmd.Action != "discard" {
			send(event{Type: "done", Text: cmd.Action})
		}
		busy.Store(false)
		// During setup detect the user's Quit without a 15-second delay.
		// The separate GitHub poll and release timers still limit network calls.
		next := 15 * time.Second
		if c.conf.GitHub && c.queued && !c.stopped {
			next = 2 * time.Second
		}
		if next != period {
			period = next
			timer.Reset(period)
		}
	}
}
func dispatch(c command) {
	switch c.Action {
	case "connect", "inbox":
		blocking = true
		if c.Action == "connect" {
			c.folder = pickFolder("Select the synced approved library with EmoteSwap.library.json.")
		} else {
			c.folder = pickFolder("Select the separate folder with EmoteSwap.suggestions.json.")
		}
		blocking = false
		if c.folder == "" {
			send(event{Type: "done", Text: "cancel"})
			return
		}
	case "copy", "copyMissing", "copyReport":
		text := ""
		notice := "Copied. Paste into Teams with Ctrl+V."
		if lastStatus != nil {
			if c.Action == "copy" {
				for _, p := range lastStatus.Items {
					if p.Slot == c.Slot {
						text = catalog[p.Slot].Character
						break
					}
				}
			}
			if c.Action == "copyMissing" && lastStatus.Result != nil {
				var codes []string
				for _, k := range lastStatus.Result.Missing {
					if glyph := catalog[k].Character; glyph != "" {
						codes = append(codes, glyph)
					}
				}
				text = strings.Join(codes, " ")
				notice = "Copied missing emoji. Paste in an unsent self-chat draft, wait for images to load, then clear it."
			}
			if c.Action == "copyReport" && lastStatus.Result != nil {
				text = lastStatus.Result.summary()
				notice = "Copied the count-only report."
			}
		}
		if !copyText(text) {
			send(event{Type: "error", Bad: true, Text: "Clipboard busy or no matching emoji. Try again."})
		} else {
			send(event{Type: "toast", Text: notice})
		}
		return
	}
	select {
	case workerActions <- c:
	default:
		send(event{Type: "error", Bad: true, Text: "Please wait for the current task."})
		send(event{Type: "done", Text: c.Action})
	}
}
func wndProc(w uintptr, msg uint32, a, b uintptr) uintptr {
	switch msg {
	case 2:
		ui.NewProc("PostQuitMessage").Call(0)
		return 0
	case 0x10:
		if busy.Load() || blocking {
			message("EmoteSwap is finishing a task. Please wait a moment before closing.")
			return 0
		}
		exiting.Store(true)
		if ready {
			pane.ShuttingDown()
		}
		ui.NewProc("DestroyWindow").Call(w)
		return 0
	case 5:
		if ready && a != 1 {
			pane.Resize()
		}
		return 0
	case 3:
		if ready {
			_ = pane.NotifyParentWindowPositionChanged()
		}
	case 7:
		if ready {
			pane.Focus()
		}
		return 0
	case wmEvent:
		select {
		case e := <-events:
			if e.View != nil {
				lastStatus = e.View
			}
			if ready && !exiting.Load() {
				payload, err := json.Marshal(e)
				if err == nil {
					pane.Eval("window.EmoteReceive && window.EmoteReceive(" + string(payload) + ")")
				}
			}
		default:
		}
		return 0
	case wmCmd:
		select {
		case c := <-guiActions:
			dispatch(c)
		default:
		}
		return 0
	}
	r, _, _ := ui.NewProc("DefWindowProcW").Call(w, uintptr(msg), a, b)
	return r
}
func showWindow() bool {
	h, _, _ := kernel.NewProc("GetModuleHandleW").Call(0)
	icon, _, _ := ui.NewProc("LoadIconW").Call(h, 1)
	cursor, _, _ := ui.NewProc("LoadCursorW").Call(0, 32512)
	wc := windowClass{Module: h, Callback: windows.NewCallback(wndProc), Name: wstr("EmoteSwapClient23"), Icon: icon, SmallIcon: icon, Cursor: cursor, Brush: 6}
	wc.Size = uint32(unsafe.Sizeof(wc))
	if res, _, _ := ui.NewProc("RegisterClassExW").Call(uintptr(unsafe.Pointer(&wc))); res == 0 {
		return false
	}
	width, _, _ := ui.NewProc("GetSystemMetrics").Call(0)
	height, _, _ := ui.NewProc("GetSystemMetrics").Call(1)
	dpi := uintptr(96)
	if f := ui.NewProc("GetDpiForSystem"); f.Find() == nil {
		dpi, _, _ = f.Call()
	}
	sw, sh := min(width*94/100, 1088*dpi/96), min(height*90/100, 792*dpi/96)
	hwnd, _, _ = ui.NewProc("CreateWindowExW").Call(0, uintptr(unsafe.Pointer(wc.Name)), uintptr(unsafe.Pointer(wstr("EmoteSwap  ·  Windows beta"))), 0x00cf0000|0x02000000, (width-sw)/2, (height-sh)/2, sw, sh, 0, 0, h, 0)
	runtime.KeepAlive(wc)
	return hwnd != 0
}
func main() {
	revealInstaller = func(file string) error {
		dir, e := windows.GetWindowsDirectory()
		if e != nil {
			return e
		}
		return exec.Command(filepath.Join(dir, "explorer.exe"), "/select,", file).Start()
	}
	// go-webview2 initializes the UI thread as an STA before main.
	runtime.LockOSThread()
	lock, e := windows.CreateMutex(nil, false, wstr(`Local\EmoteSwap_Desktop_23`))
	if e != nil {
		message("EmoteSwap is already running or could not start. Check the taskbar.")
		return
	}
	defer windows.CloseHandle(lock)
	local, e := windows.KnownFolderPath(windows.FOLDERID_LocalAppData, 0)
	if e != nil {
		message("Windows local app storage is unavailable.")
		return
	}
	home := filepath.Join(local, "EmoteSwap")
	if e = os.MkdirAll(home, 0700); e != nil || !privateDir(home) {
		message("Could not open the EmoteSwap data folder.")
		return
	}
	if !showWindow() {
		message("Could not open the EmoteSwap window.")
		return
	}
	pane = edge.NewChromium()
	pane.DataPath = filepath.Join(home, "Viewer")
	pane.SetGlobalPermission(edge.CoreWebView2PermissionStateDeny)
	pane.SetErrorCallback(func(error) {
		message("EmoteSwap couldn’t load the Windows interface. Check that Microsoft Edge WebView2 Runtime is available and restart EmoteSwap.")
	})
	pane.MessageCallback = func(msg string, sender *edge.ICoreWebView2, args *edge.ICoreWebView2WebMessageReceivedEventArgs) {
		if len(msg) > 21335000 || exiting.Load() {
			return
		}
		page, e := args.GetSource()
		if e != nil || page != "about:blank" {
			return
		}
		var c command
		if json.Unmarshal([]byte(msg), &c) != nil || c.Token != token || len(c.Action) > 24 || len(c.Slots) > 32 || len(c.Code) > 200 || len(c.Alias) > 200 || len(c.Image) > 21333336 {
			return
		}
		select {
		case guiActions <- c:
			post.Call(hwnd, wmCmd, 0, 0)
		default:
		}
	}
	if !pane.Embed(hwnd) || exiting.Load() {
		return
	}
	if s, e := pane.GetSettings(); e == nil {
		_ = s.PutIsStatusBarEnabled(false)
		_ = s.PutAreDefaultContextMenusEnabled(false)
		_ = s.PutAreDevToolsEnabled(false)
	}
	_ = pane.PutIsGeneralAutofillEnabled(false)
	_ = pane.PutIsPasswordAutosaveEnabled(false)
	_ = pane.PutIsSwipeNavigationEnabled(false)
	_ = pane.AllowExternalDrag(false)
	ready = true
	pane.SetBackgroundColour(247, 248, 252, 255)
	html := appHTML(token)
	if len(html) < 1000 || len(html) > 1950000 {
		message("Missing local interface.")
		return
	}
	watch := new(teamWatch)
	client := &client{home: home, local: local, stoppedNow: watch.stopped, send: send}
	go run(client)
	pane.NavigateToString(html)
	pane.Resize()
	_ = pane.Show()
	ui.NewProc("ShowWindow").Call(hwnd, 5)
	ui.NewProc("UpdateWindow").Call(hwnd)
	var msg winMessage
	for {
		r, _, _ := ui.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0)
		if int32(r) <= 0 {
			if int32(r) < 0 {
				message("Could not process the current window.")
			}
			break
		}
		ui.NewProc("TranslateMessage").Call(uintptr(unsafe.Pointer(&msg)))
		ui.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&msg)))
	}
}
