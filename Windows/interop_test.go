package main

import (
	"image"
	"image/color"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Driven by integration/Bridge.swift. Only operate in the Swift test root with
// an ephemeral marker. Does not use the production publisher identity.
func TestMacBridge(t *testing.T) {
	d := os.Getenv("ES_BRIDGE")
	if d == "" {
		t.Skip("Run from the Swift integration driver")
	}
	if !strings.HasPrefix(filepath.Base(d), "EmoteSwap-Tests-") || string(fileForTest(t, filepath.Join(d, "temporary"))) != os.Getenv("ES_NONCE") || len(os.Getenv("ES_NONCE")) != 36 {
		t.Fatal("Require a temporary test library")
	}
	dir, in := filepath.Join(d, "Approved"), filepath.Join(d, "Inbox")
	h, e := parseHeader(fileForTest(t, filepath.Join(dir, marker)))
	must(t, e)
	if code(h.Signer) != os.Getenv("ES_BRIDGE_CODE") {
		t.Fatal("Publisher verification differs")
	}
	l, e := loadLibrary(dir, h.pin(), nil, "")
	must(t, e)
	if len(l.Images) == 2 {
		if l.Images["dodo"] == nil || l.Images["dodo"].Alias != "moving" || l.Images["ladder"].Alias != "first" {
			t.Fatal("Unexpected Mac assignments")
		}
		delays, e := checkArt(l.Images["dodo"].Motion, 0, 300)
		must(t, e)
		if len(delays) != 84 || sumMS(delays) != 84*40 {
			t.Fatal("Playback changed")
		}
		t.Log("Mac approval verified and all 84 frames retained")
		return
	}
	if len(l.Images) != 1 || l.Images["ladder"] == nil {
		t.Fatal("Wrong test fixture")
	}
	var m Movie
	for i := 0; i < 84; i++ {
		frame := image.NewNRGBA(image.Rect(0, 0, 24, 16))
		for y := 1; y < 15; y++ {
			for x := 0; x < 21; x++ {
				frame.SetNRGBA(x, y, color.NRGBA{uint8(i * 3), uint8(y * 16), uint8(x * 10), 255})
			}
		}
		m.Frames = append(m.Frames, frame)
		m.Delays = append(m.Delays, 40)
	}
	raw, e := m.encode(40, 300, 1)
	must(t, e)
	pic, e := normalize(raw, true)
	must(t, e)
	for _, a := range []struct {
		kind, k, dest, name string
		art                 *Record
	}{
		{"artwork", "dodo", "", "moving", pic}, {"rename", "ladder", "", "renamed", nil}, {"move", "ladder", "worm", "", nil}, {"remove", "ladder", "", "", nil},
	} {
		p, e := l.proposal(a.kind, a.k, a.dest, a.name, a.art)
		must(t, e)
		must(t, submit(dir, in, l, p))
	}
	t.Log("Sent four independent requests to the temporary Mac test inbox")
}
