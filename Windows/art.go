// Decode only bounded raster images. Normalized shared records contain
// freshly rendered pixels and delays, with no original EXIF or filenames.
package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	xdraw "golang.org/x/image/draw"
	"golang.org/x/image/webp"
	"hash/crc32"
	"image"
	"image/color"
	"image/draw"
	"image/gif"
	"image/jpeg"
	"image/png"
	"math"
	"sync"
)

var (
	be     = binary.BigEndian
	le     = binary.LittleEndian
	pngSig = []byte("\x89PNG\r\n\x1a\n")
	errArt = errors.New("Use a valid PNG, APNG, JPEG, GIF or WebP up to 16 MB and 300 frames. Try a smaller image.")
	errBig = errors.New("This animation is too large for the shared library. Shorten it or reduce its complexity.")
)

func absInt(n int) int {
	if n < 0 {
		return -n
	}
	return n
}
func sumMS(d []int) int {
	n := 0
	for _, v := range d {
		n += v
	}
	return n
}
func saneDelay(d int) int {
	if d < 10 {
		return 100
	}
	return min(d, 10000)
}
func safeCanvas(w, h, n int) bool {
	return w > 0 && w <= 8192 && h > 0 && h <= 8192 && n > 0 && n <= 300 && w*h*n <= 36000000
}

type Movie struct {
	Frames []*image.NRGBA
	Delays []int
}

func (m Movie) at(i, n int) int {
	if n == len(m.Frames) {
		return i
	}
	tick := i * sumMS(m.Delays) / n
	for j, d := range m.Delays {
		tick -= d
		if tick < 0 {
			return j
		}
	}
	return len(m.Frames) - 1
}

// Teams advances native emoji sheets at 24 fps. Sample whole loops so
// short source clips don't stretch over the entire strip.
func (m Movie) spriteIndex(i, frames int) int {
	if len(m.Frames) <= 1 {
		return 0
	}
	duration := sumMS(m.Delays)
	if duration <= 0 {
		return 0
	}
	loops := max(1, min(frames/2, (frames*1000+12*duration)/(24*duration)))
	tick := (i * loops % frames) * duration / frames
	for j, delay := range m.Delays {
		tick -= delay
		if tick < 0 {
			return j
		}
	}
	return len(m.Frames) - 1
}

// Avoid a 100 ms hold in players that clamp 10 ms durations.
func playbackDelays(input []int) []int {
	out := append([]int(nil), input...)
	extra := 0
	for i, d := range out {
		out[i] = max(11, d)
		extra += out[i] - d
	}
	for i, d := range out {
		if extra == 0 {
			break
		}
		take := min(d-11, extra)
		out[i] -= take
		extra -= take
	}
	return out
}
func copyNRGBA(src image.Image) *image.NRGBA {
	r := src.Bounds()
	dst := image.NewNRGBA(image.Rect(0, 0, r.Dx(), r.Dy()))
	draw.Draw(dst, dst.Rect, src, r.Min, draw.Src)
	return dst
}
func (m *Movie) composite(canvas *image.NRGBA, part image.Image, x, y, delay, clear int, over bool) error {
	b := part.Bounds()
	r := image.Rect(x, y, x+b.Dx(), y+b.Dy())
	if !r.In(canvas.Rect) || clear < 0 || clear > 2 {
		return errArt
	}
	var old *image.NRGBA
	if clear == 2 {
		old = copyNRGBA(canvas)
	}
	op := draw.Src
	if over {
		op = draw.Over
	}
	draw.Draw(canvas, r, part, b.Min, op)
	m.Frames = append(m.Frames, copyNRGBA(canvas))
	m.Delays = append(m.Delays, saneDelay(delay))
	if clear == 1 {
		draw.Draw(canvas, r, image.Transparent, image.Point{}, draw.Src)
	}
	if clear == 2 {
		copy(canvas.Pix, old.Pix)
	}
	return nil
}
func still(src image.Image, e error) (Movie, error) {
	if e != nil || src == nil {
		return Movie{}, errArt
	}
	return Movie{[]*image.NRGBA{copyNRGBA(src)}, []int{100}}, nil
}
func chunk(b *bytes.Buffer, name string, d []byte) {
	var word [4]byte
	be.PutUint32(word[:], uint32(len(d)))
	b.Write(word[:])
	off := b.Len()
	b.WriteString(name)
	b.Write(d)
	be.PutUint32(word[:], crc32.ChecksumIEEE(b.Bytes()[off:]))
	b.Write(word[:])
}

// Framing and CRC validation applies even to chunks ignored by image/png.
func chunks(raw []byte, visit func(string, []byte) error) error {
	if !bytes.HasPrefix(raw, pngSig) {
		return errArt
	}
	for i, c := 8, 0; i+12 <= len(raw) && c < 30000; c++ {
		n := int(be.Uint32(raw[i:]))
		if i+12+n > len(raw) {
			return errArt
		}
		if be.Uint32(raw[i+8+n:]) != crc32.ChecksumIEEE(raw[i+4:i+8+n]) {
			return errArt
		}
		name := string(raw[i+4 : i+8])
		if (c == 0) != (name == "IHDR") {
			return errArt
		}
		if e := visit(name, raw[i+8:i+8+n]); e != nil {
			return e
		}
		i += 12 + n
		if name == "IEND" {
			if n != 0 || i != len(raw) {
				return errArt
			}
			return nil
		}
	}
	return errArt
}

type pngFrame struct {
	w, h, x, y, delay, clear int
	over                     bool
	parts                    [][]byte
}

func readPNG(b []byte, edge, limit int) (Movie, error) {
	var header []byte
	var palette bytes.Buffer
	var f []pngFrame
	var w, h, seq, n int
	var idat bool
	e := chunks(b, func(k string, d []byte) error {
		switch k {
		case "IHDR":
			if len(d) != 13 {
				return errArt
			}
			header = bytes.Clone(d)
			w = int(be.Uint32(d))
			h = int(be.Uint32(d[4:]))
			if !safeCanvas(w, h, 1) || (edge == 0 && (w != 64 && w != 80 && w != 96)) || (edge > 0 && w != edge) || (edge >= 0 && w != h) {
				return errArt
			}
		case "acTL":
			if len(d) != 8 || idat || n != 0 {
				return errArt
			}
			n = int(be.Uint32(d))
			if n > limit || !safeCanvas(w, h, n) {
				return errArt
			}
		case "PLTE", "tRNS":
			if idat || palette.Len()+len(d) > 1500 {
				return errArt
			}
			chunk(&palette, k, d)
		case "fcTL":
			if len(d) != 26 || int(be.Uint32(d)) != seq || len(f) >= n {
				return errArt
			}
			seq++
			a := int(be.Uint16(d[20:]))
			den := int(be.Uint16(d[22:]))
			if den == 0 {
				den = 100
			}
			q := pngFrame{w: int(be.Uint32(d[4:])), h: int(be.Uint32(d[8:])), x: int(be.Uint32(d[12:])), y: int(be.Uint32(d[16:])), delay: (a*1000 + den/2) / den, clear: int(d[24]), over: d[25] == 1}
			if !safeCanvas(q.w, q.h, 1) || q.x+q.w > w || q.y+q.h > h || d[24] > 2 || d[25] > 1 {
				return errArt
			}
			f = append(f, q)
		case "IDAT":
			if len(f) > 1 {
				return errArt
			}
			idat = true
			if len(f) > 0 {
				f[0].parts = append(f[0].parts, d)
			}
		case "fdAT":
			if len(d) < 4 || !idat || len(f) == 0 || int(be.Uint32(d)) != seq {
				return errArt
			}
			seq++
			i := len(f) - 1
			f[i].parts = append(f[i].parts, d[4:])
		}
		return nil
	})
	if e != nil || !idat || len(f) != n {
		return Movie{}, errArt
	}
	if n == 0 {
		return still(png.Decode(bytes.NewReader(b)))
	}
	canvas := image.NewNRGBA(image.Rect(0, 0, w, h))
	var m Movie
	for _, q := range f {
		var frame bytes.Buffer
		frame.Write(pngSig)
		be.PutUint32(header, uint32(q.w))
		be.PutUint32(header[4:], uint32(q.h))
		chunk(&frame, "IHDR", header)
		frame.Write(palette.Bytes())
		for _, d := range q.parts {
			chunk(&frame, "IDAT", d)
		}
		chunk(&frame, "IEND", nil)
		im, e := png.Decode(&frame)
		if e != nil || m.composite(canvas, im, q.x, q.y, q.delay, q.clear, q.over) != nil {
			return Movie{}, errArt
		}
	}
	return m, nil
}
func checkArt(p []byte, edge, limit int) ([]int, error) {
	m, e := readPNG(p, edge, limit)
	return m.Delays, e
}

// Count image descriptors before DecodeAll allocates pixel buffers.
func gifCount(b []byte) (int, error) {
	if len(b) < 13 {
		return 0, errArt
	}
	w, h := int(le.Uint16(b[6:])), int(le.Uint16(b[8:]))
	if !safeCanvas(w, h, 1) {
		return 0, errArt
	}
	pal := func(f byte) int {
		if f&128 == 0 {
			return 0
		}
		return 6 << uint(f&7)
	}
	i, n := 13+pal(b[10]), 0
	for i < len(b) {
		tag := b[i]
		i++
		switch tag {
		case 0x3b:
			if n > 0 {
				return n, nil
			}
			return 0, errArt
		case 0x21:
			i++
		case 0x2c:
			n++
			if i+9 > len(b) || !safeCanvas(w, h, n) {
				return 0, errArt
			}
			if int(le.Uint16(b[i:]))+int(le.Uint16(b[i+4:])) > w || int(le.Uint16(b[i+2:]))+int(le.Uint16(b[i+6:])) > h {
				return 0, errArt
			}
			i += 10 + pal(b[i+8])
		default:
			return 0, errArt
		}
		for {
			if i >= len(b) {
				return 0, errArt
			}
			size := int(b[i])
			i++
			if size == 0 {
				break
			}
			i += size
		}
	}
	return 0, errArt
}
func readGIF(b []byte) (Movie, error) {
	n, e := gifCount(b)
	if e != nil {
		return Movie{}, errArt
	}
	g, e := gif.DecodeAll(bytes.NewReader(b))
	if e != nil || len(g.Image) != n {
		return Movie{}, errArt
	}
	canvas := image.NewNRGBA(image.Rect(0, 0, g.Config.Width, g.Config.Height))
	var m Movie
	for i, im := range g.Image {
		mode := 0
		if len(g.Disposal) > i {
			switch g.Disposal[i] {
			case gif.DisposalBackground:
				mode = 1
			case gif.DisposalPrevious:
				mode = 2
			}
		}
		if m.composite(canvas, im, im.Rect.Min.X, im.Rect.Min.Y, g.Delay[i]*10, mode, true) != nil {
			return Movie{}, errArt
		}
	}
	return m, nil
}
func little24(b []byte) int { return int(b[0]) | int(b[1])<<8 | int(b[2])<<16 }
func readWebP(b []byte) (Movie, error) {
	if len(b) < 20 || string(b[8:12]) != "WEBP" || int(le.Uint32(b[4:]))+8 != len(b) {
		return Movie{}, errArt
	}
	var w, h int
	var canvas *image.NRGBA
	var m Movie
	for i := 12; i < len(b); {
		if i+8 > len(b) {
			return Movie{}, errArt
		}
		n := int(le.Uint32(b[i+4:]))
		if i+8+n+(n&1) > len(b) {
			return Movie{}, errArt
		}
		k := string(b[i : i+4])
		d := b[i+8 : i+8+n]
		i += 8 + n + (n & 1)
		if k == "VP8X" {
			if n != 10 || w != 0 {
				return Movie{}, errArt
			}
			w = little24(d[4:]) + 1
			h = little24(d[7:]) + 1
			if !safeCanvas(w, h, 1) {
				return Movie{}, errArt
			}
			if d[0]&2 != 0 {
				canvas = image.NewNRGBA(image.Rect(0, 0, w, h))
			}
		}
		if k != "ANMF" {
			continue
		}
		if canvas == nil || n < 24 || !safeCanvas(w, h, len(m.Frames)+1) {
			return Movie{}, errArt
		}
		x, y := 2*little24(d), 2*little24(d[3:])
		fw, fh := 1+little24(d[6:]), 1+little24(d[9:])
		if x+fw > w || y+fh > h || d[15] > 3 {
			return Movie{}, errArt
		}
		// Rebuild a still RIFF for the bounded Go WebP decoder.
		riff := []byte("RIFF____WEBP")
		if string(d[16:20]) == "ALPH" {
			riff = append(riff, []byte("VP8X\x0a\x00\x00\x00\x10\x00\x00\x00")...)
			riff = append(riff, d[6:12]...)
		}
		riff = append(riff, d[16:]...)
		le.PutUint32(riff[4:], uint32(len(riff)-8))
		cfg, e := webp.DecodeConfig(bytes.NewReader(riff))
		if e != nil || cfg.Width != fw || cfg.Height != fh {
			return Movie{}, errArt
		}
		im, e := webp.Decode(bytes.NewReader(riff))
		if e != nil || im.Bounds().Dx() != fw || im.Bounds().Dy() != fh || m.composite(canvas, im, x, y, little24(d[12:]), int(d[15]&1), d[15]&2 == 0) != nil {
			return Movie{}, errArt
		}
	}
	if canvas != nil {
		if len(m.Frames) == 0 {
			return Movie{}, errArt
		}
		return m, nil
	}
	c, e := webp.DecodeConfig(bytes.NewReader(b))
	if e != nil || !safeCanvas(c.Width, c.Height, 1) {
		return Movie{}, errArt
	}
	return still(webp.Decode(bytes.NewReader(b)))
}
func importMovie(b []byte) (Movie, error) {
	if len(b) < 12 || len(b) > 16000000 {
		return Movie{}, errArt
	}
	switch {
	case bytes.HasPrefix(b, pngSig):
		return readPNG(b, -1, 300)
	case string(b[:3]) == "GIF":
		return readGIF(b)
	case string(b[:4]) == "RIFF":
		return readWebP(b)
	case b[0] == 0xff && b[1] == 0xd8:
		c, e := jpeg.DecodeConfig(bytes.NewReader(b))
		if e != nil || !safeCanvas(c.Width, c.Height, 1) {
			return Movie{}, errArt
		}
		return still(jpeg.Decode(bytes.NewReader(b)))
	}
	return Movie{}, errArt
}
func square(src image.Image, edge int) *image.NRGBA {
	dst := image.NewNRGBA(image.Rect(0, 0, edge, edge))
	sz := src.Bounds().Size()
	scale := float64(edge) / float64(max(sz.X, sz.Y))
	w, h := max(1, int(math.Round(float64(sz.X)*scale))), max(1, int(math.Round(float64(sz.Y)*scale)))
	r := image.Rect(0, 0, w, h).Add(image.Pt((edge-w)/2, (edge-h)/2))
	xdraw.CatmullRom.Scale(dst, r, src, src.Bounds(), draw.Src, nil)
	for i := 0; i < len(dst.Pix); i += 4 {
		if dst.Pix[i+3] == 0 {
			clear(dst.Pix[i : i+3])
		}
	}
	return dst
}

type encPool struct{ sync.Pool }

func (e *encPool) Get() *png.EncoderBuffer  { v, _ := e.Pool.Get().(*png.EncoderBuffer); return v }
func (e *encPool) Put(p *png.EncoderBuffer) { e.Pool.Put(p) }

var pngEncoder = png.Encoder{BufferPool: &encPool{}}

func onePNG(im image.Image) ([]byte, error) {
	var b bytes.Buffer
	e := pngEncoder.Encode(&b, im)
	return b.Bytes(), e
}

// Ensure a common RGBA pixel format even when a particular frame is opaque.
type alphaFrame struct{ *image.NRGBA }

func (f alphaFrame) Opaque() bool            { return false }
func (f alphaFrame) ColorModel() color.Model { return color.NRGBAModel }
func (m Movie) encode(edge, limit, strip int) ([]byte, error) {
	if len(m.Frames) == 0 || len(m.Delays) != len(m.Frames) || limit < 1 || edge < 8 || edge > 256 || strip < 1 || strip > 300 || edge*strip > 32768 {
		return nil, errArt
	}
	if strip > 1 {
		sheet := image.NewNRGBA(image.Rect(0, 0, edge, edge*strip))
		last := -1
		var frame *image.NRGBA
		for i := 0; i < strip; i++ {
			j := m.spriteIndex(i, strip)
			if j != last {
				frame = square(m.Frames[j], edge)
				last = j
			}
			draw.Draw(sheet, image.Rect(0, edge*i, edge, (i+1)*edge), frame, image.Point{}, draw.Src)
		}
		return onePNG(sheet)
	}
	n := min(limit, len(m.Frames))
	if n == 1 {
		return onePNG(square(m.Frames[0], edge))
	}
	var out bytes.Buffer
	total := sumMS(m.Delays)
	delays := playbackDelays(m.Delays)
	seq := uint32(0)
	for i := 0; i < n; i++ {
		b, e := onePNG(alphaFrame{square(m.Frames[m.at(i, n)], edge)})
		if e != nil || len(b) < 33 || b[25] != 6 {
			return nil, errArt
		}
		if i == 0 {
			out.Write(b[:33])
			var ac [8]byte
			be.PutUint32(ac[:], uint32(n))
			chunk(&out, "acTL", ac[:])
		}
		var f [26]byte
		be.PutUint32(f[:], seq)
		seq++
		be.PutUint32(f[4:], uint32(edge))
		be.PutUint32(f[8:], uint32(edge))
		delay := delays[i]
		if len(m.Frames) != n {
			delay = (i+1)*total/n - i*total/n
		}
		if delay > 10000 {
			return nil, errBig
		}
		be.PutUint16(f[20:], uint16(max(10, delay)))
		be.PutUint16(f[22:], 1000)
		chunk(&out, "fcTL", f[:])
		if e := chunks(b, func(k string, d []byte) error {
			if k == "IDAT" {
				if i == 0 {
					chunk(&out, k, d)
				} else {
					p := make([]byte, len(d)+4)
					be.PutUint32(p, seq)
					seq++
					copy(p[4:], d)
					chunk(&out, "fdAT", p)
				}
			}
			return nil
		}); e != nil {
			return nil, e
		}
		if out.Len() > 8000000 {
			return nil, errBig
		}
	}
	chunk(&out, "IEND", nil)
	return out.Bytes(), nil
}
func normalize(b []byte, animate bool) (*Record, error) {
	m, e := importMovie(b)
	if e != nil {
		return nil, e
	}
	if !animate {
		m.Frames = m.Frames[:1]
		m.Delays = m.Delays[:1]
	}
	base, e := m.encode(160, 72, 1)
	if e != nil || len(base) > 8000000 {
		return nil, errBig
	}
	r := &Record{Schema: 1, Kind: "artwork", PNG: base, Animate: len(m.Frames) > 1}
	if len(m.Frames) > 72 {
		for _, edge := range []int{96, 80, 64} {
			extra, e := m.encode(edge, 300, 1)
			if e == nil && len(base)+len(extra) <= 8900000 {
				r.Motion = extra
				return r, nil
			}
		}
		return nil, errBig
	}
	return r, nil
}
