package main

import (
	"bytes"
	xdraw "golang.org/x/image/draw"
	"image"
	"image/color"
	"image/draw"
	"math"
	"sort"
)

type renderInfo struct {
	Motion        bool
	Compact       bool
	StillFallback bool
}
type renderJob struct {
	raw Movie
}

func prepare(r *Record) (renderJob, error) {
	m, err := importMovie(r.image())
	if err != nil {
		return renderJob{}, err
	}
	if !r.Animate {
		m.Frames = m.Frames[:1]
		m.Delays = m.Delays[:1]
	}
	return renderJob{m}, nil
}

// The fixed-size Windows layout may hold as little as 1 KB per image.
// Prefer a sharp still to a stuttering loop. Never drop or retime isolated
// frames in a moving square. Native sprite sheets keep their original layout.
func (j renderJob) render(w, h int, coding string, budget int) ([]byte, renderInfo, error) {
	m := j.raw
	moving := len(m.Frames) > 1
	if w < 8 || w > 256 || h < 1 || h > 300 || h*w > 32768 || w*w*h > 4500000 || len(m.Frames) == 0 {
		return nil, renderInfo{}, errFit
	}
	if budget == 0 || h > 1 || !moving || len(m.Frames)*80 < budget {
		img, e := m.encode(w, 300, h)
		if e == nil {
			if b, e := pack(img, coding, budget); e == nil {
				return b, renderInfo{Motion: moving}, nil
			}
		}
	}
	if budget == 0 {
		return nil, renderInfo{}, errFit
	}
	// Try a shared palette only when there is space for every frame.
	if moving && h == 1 && len(m.Frames)*(80+w*w/8) < budget {
		for _, num := range []int{64, 16} {
			compressed, e := paletteMovie(m, w, num)
			if e == nil {
				if b, e := pack(compressed, coding, budget); e == nil {
					return b, renderInfo{Motion: true, Compact: true}, nil
				}
			}
		}
	}
	k := 0
	if moving {
		// Avoid a blank first frame if the animation fades in.
		for i, fr := range m.Frames {
			visible := 0
			for a := 3; a < len(fr.Pix); a += 4 {
				if fr.Pix[a] > 75 {
					visible++
				}
			}
			if visible*20 >= fr.Rect.Dx()*fr.Rect.Dy() {
				k = i
				break
			}
		}
	}
	if h == 1 && moving {
		raw, e := onePNG(square(m.Frames[k], w))
		if e == nil {
			if b, e := pack(raw, coding, budget); e == nil {
				return b, renderInfo{StillFallback: true}, nil
			}
		}
	}
	steps := []int{w, max(10, w*3/4), max(8, w/2), max(8, w/3), min(12, w), 8}
	for ix, side := range steps {
		if side > w || ix > 0 && side >= steps[ix-1] {
			continue
		}
		sheet := image.NewNRGBA(image.Rect(0, 0, w, w*h))
		last := -1
		var small *image.NRGBA
		for i := 0; i < h; i++ {
			src := k
			if h > 1 {
				src = m.spriteIndex(i, h)
			}
			if last != src {
				small = square(m.Frames[src], side)
				last = src
			}
			xdraw.NearestNeighbor.Scale(sheet, image.Rect(0, i*w, w, (i+1)*w), small, small.Bounds(), draw.Src, nil)
		}
		nums := []int{192, 96, 48, 24, 16, 8}
		if ix > 0 {
			nums = []int{64, 24, 16, 8, 4}
		}
		if side <= 12 {
			nums = []int{16, 8, 4}
		}
		for _, n := range nums {
			if n*3+110 > budget {
				continue
			}
			pal := paletteFor(sheet, n)
			pic := mapColors(sheet, pal)
			raw, e := onePNG(pic)
			if e != nil {
				continue
			}
			if b, e := pack(raw, coding, budget); e == nil {
				return b, renderInfo{Motion: moving && h > 1, Compact: true, StillFallback: moving && h == 1}, nil
			}
		}
	}
	return nil, renderInfo{}, errFit
}

type sample struct {
	p [4]int
	n int
}
type bucket struct {
	v            []sample
	weight, axis int
}

func partition(v []sample) bucket {
	lo, hi := [4]int{255, 255, 255, 255}, [4]int{}
	pixels := 0
	for _, s := range v {
		pixels += s.n
		for c, x := range s.p {
			lo[c] = min(lo[c], x)
			hi[c] = max(hi[c], x)
		}
	}
	b := bucket{v: v}
	for c := 0; c < 4; c++ {
		val := (hi[c] - lo[c]) * [4]int{3, 4, 2, 4}[c] * int(math.Sqrt(float64(pixels)))
		if val > b.weight {
			b.axis = c
			b.weight = val
		}
	}
	return b
}
func pixelValue(p []byte) uint32 {
	if p[3] < 15 {
		return 0
	}
	return uint32(p[0]>>3)<<14 | uint32(p[1]>>3)<<9 | uint32(p[2]>>3)<<4 | uint32(p[3]>>4)
}

// Deterministic weighted median cut. Reserve a separate transparent entry.
func paletteFor(im *image.NRGBA, limit int) color.Palette {
	totals := map[uint32]int{}
	var pts []sample
	for i := 0; i < len(im.Pix); i += 4 {
		p := im.Pix[i : i+4]
		key := pixelValue(p)
		if key == 0 {
			continue
		}
		pos, ok := totals[key]
		if !ok {
			pos = len(pts)
			totals[key] = pos
			pts = append(pts, sample{})
		}
		for c := 0; c < 4; c++ {
			pts[pos].p[c] += int(p[c])
		}
		pts[pos].n++
	}
	pal := color.Palette{color.NRGBA{}}
	if len(pts) == 0 {
		return pal
	}
	for i, p := range pts {
		for c := 0; c < 4; c++ {
			pts[i].p[c] /= p.n
		}
	}
	sections := []bucket{partition(pts)}
	for len(sections) < limit-1 {
		best := 0
		for i, b := range sections {
			if b.weight > sections[best].weight {
				best = i
			}
		}
		sel := sections[best]
		if sel.weight == 0 || len(sel.v) < 2 {
			break
		}
		v := sel.v
		sort.Slice(v, func(i, j int) bool { return v[i].p[sel.axis] < v[j].p[sel.axis] })
		n := 0
		for _, p := range v {
			n += p.n
		}
		cut, seen := 0, 0
		for cut < len(v)-1 && seen*2 < n {
			seen += v[cut].n
			cut++
		}
		sections[best] = partition(v[:cut])
		sections = append(sections, partition(v[cut:]))
	}
	for _, box := range sections {
		var p [4]int
		var n int
		for _, s := range box.v {
			for c := 0; c < 4; c++ {
				p[c] += s.p[c] * s.n
			}
			n += s.n
		}
		pal = append(pal, color.NRGBA{uint8(p[0] / n), uint8(p[1] / n), uint8(p[2] / n), uint8(p[3] / n)})
	}
	return pal
}
func mapColors(im *image.NRGBA, pal color.Palette) *image.Paletted {
	out := image.NewPaletted(im.Bounds(), pal)
	index := map[uint32]uint8{0: 0}
	for i := 0; i < len(im.Pix); i += 4 {
		p := im.Pix[i : i+4]
		k := pixelValue(p)
		v, ok := index[k]
		if !ok {
			best := 1 << 30
			for n := 1; n < len(pal); n++ {
				c := pal[n].(color.NRGBA)
				r, g, b, a := int(c.R)-int(p[0]), int(c.G)-int(p[1]), int(c.B)-int(p[2]), int(c.A)-int(p[3])
				d := 3*r*r + 4*g*g + 2*b*b + 4*a*a
				if d < best {
					v = uint8(n)
					best = d
				}
			}
			index[k] = v
		}
		out.Pix[i/4] = v
	}
	return out
}
func paletteMovie(m Movie, w, limit int) ([]byte, error) {
	count := len(m.Frames)
	if count*w*w > 4500000 {
		return nil, errFit
	}
	all := image.NewNRGBA(image.Rect(0, 0, w, w*count))
	for i, fr := range m.Frames {
		draw.Draw(all, image.Rect(0, i*w, w, (i+1)*w), square(fr, w), image.Point{}, draw.Src)
	}
	pal := mapColors(all, paletteFor(all, limit))
	var out bytes.Buffer
	out.Write(pngSig)
	seq := uint32(0)
	delays := playbackDelays(m.Delays)
	for i := 0; i < count; i++ {
		pic := pal.SubImage(image.Rect(0, i*w, w, (i+1)*w)).(*image.Paletted)
		b, e := onePNG(pic)
		if e != nil {
			return nil, e
		}
		if i == 0 {
			if e = chunks(b, func(k string, d []byte) error {
				if k == "IHDR" || k == "PLTE" || k == "tRNS" {
					chunk(&out, k, d)
				}
				return nil
			}); e != nil {
				return nil, e
			}
			var ac [8]byte
			be.PutUint32(ac[:], uint32(count))
			chunk(&out, "acTL", ac[:])
		}
		var fc [26]byte
		be.PutUint32(fc[:], seq)
		seq++
		be.PutUint32(fc[4:], uint32(w))
		be.PutUint32(fc[8:], uint32(w))
		be.PutUint16(fc[20:], uint16(delays[i]))
		be.PutUint16(fc[22:], 1000)
		chunk(&out, "fcTL", fc[:])
		if e = chunks(b, func(k string, d []byte) error {
			if k == "IDAT" {
				if i == 0 {
					chunk(&out, k, d)
				} else {
					v := be.AppendUint32(nil, seq)
					seq++
					chunk(&out, "fdAT", append(v, d...))
				}
			}
			return nil
		}); e != nil {
			return nil, e
		}
	}
	chunk(&out, "IEND", nil)
	return out.Bytes(), nil
}
