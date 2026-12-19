module emoteswap.local/windows

go 1.27.5

require (
	github.com/andybalholm/brotli v1.3.0
	github.com/wailsapp/go-webview2 v1.0.23
	golang.org/x/image v0.49.0
	golang.org/x/sys v0.51.0
)

require github.com/jchv/go-winloader v0.0.0-20210711035445-715c2860da7e // indirect

require emoteswap.local/ui v0.0.0

replace emoteswap.local/ui => ../SharedUI
