// Only public PNGs from the built-in Microsoft Teams emoji catalogue qualify.
// The app never sends a network request for a cache key or inspects chat bodies.
package main

import (
	"bytes"
	"compress/gzip"
	"crypto/md5" // Existing Content-MD5 resource metadata, not authentication.
	"encoding/base64"
	"errors"
	"github.com/andybalholm/brotli"
	"hash/crc32"
	"image/png"
	"io"
	"regexp"
	"strconv"
	"strings"
)

var errCache = errors.New("Unrecognized or changed emoji cache entry.")
var errFit = errors.New("The image cannot fit this cached size.")

const maxPayload = 8000000
const prefixCDN = "https://teams.public.onecdn.static.microsoft/evergreen-assets/personal-expressions/v2/assets/emoticons/"

var exactKey = regexp.MustCompile(`^(?:[0-9]{1,5}/[0-9]{1,5}/(?:_dk_(?:[a-z]{1,2}_)?https://(?:[a-z0-9-]+\.)*(?:microsoft\.com|microsoft\.us|microsoft|cloud\.microsoft|office\.com) https://(?:[a-z0-9-]+\.)*(?:microsoft\.com|microsoft\.us|microsoft|cloud\.microsoft|office\.com) )?)?https://(?:teams\.public\.onecdn\.static\.microsoft|statics\.teams\.cdn\.office\.net)/evergreen-assets/personal-expressions/v2/assets/emoticons/([a-z0-9][a-z0-9_-]{0,69})/default/([1-9][0-9]{0,2})(_anim)?_f(_s[1-6])?\.png(?:\?(?:v|ver|version|rev|hash|etag)=v?[0-9]{1,5})?$`)
var versionKey = regexp.MustCompile(`\?v=v[0-9]{1,5}$`)
var httpOK = regexp.MustCompile(`^HTTP/(?:1\.[01]|[23](?:\.0)?) 200(?: |$)`)
var widths = []int{20, 30, 40, 50, 60, 100}

type target struct {
	slot      string
	edge      int
	strip     bool
	digits    int
	canExtend bool
}

func parseKey(key []byte) (target, bool) {
	if len(key) > 1024 || !bytes.Contains(key, []byte("/assets/emoticons/")) {
		return target{}, false
	}
	m := exactKey.FindSubmatchIndex(key)
	if m == nil {
		return target{}, false
	}
	id := string(key[m[2]:m[3]])
	w, e := strconv.Atoi(string(key[m[4]:m[5]]))
	if e != nil || !slotOK(id) || w < 8 || w > 256 {
		return target{}, false
	}
	simple := m[8] < 0 && versionKey.Match(key)
	return target{id, w, m[6] >= 0, m[4], simple}, true
}

type pngInfo struct {
	coding                           string
	start, end, aligned, left, right int
	public, seedable                 bool
	variesByEncoding, publicOrigin   bool
	checksum                         []byte
}

func metadata(b []byte, length int) (pngInfo, error) {
	var p pngInfo
	if len(b) < 40 || len(b) > 256000 || len(b)%4 != 0 || int(le.Uint32(b)) != len(b)-4 {
		return p, errCache
	}
	s := bytes.Index(b, []byte("HTTP/"))
	if s != 28 && s != 32 && s != 36 && s != 40 {
		return p, errCache
	}
	end := s + int(le.Uint32(b[s-4:]))
	pad := (end + 3) &^ 3
	if pad > len(b) || end < s+16 || b[end-1] != 0 || b[end-2] != 0 {
		return p, errCache
	}
	for _, a := range b[end:pad] {
		if a != 0 {
			return p, errCache
		}
	}
	p.start, p.end, p.aligned = s, end, pad
	i := bytes.IndexByte(b[s:end], 0)
	if i < 0 || !httpOK.Match(b[s:s+i]) {
		return p, errCache
	}
	hasType := false
	mayCopy := true
	safeTemplate := true
	for j := s + i + 1; j < end-1; {
		n := bytes.IndexByte(b[j:end], 0)
		if n < 2 {
			return p, errCache
		}
		line := b[j : j+n]
		colon := bytes.IndexByte(line, ':')
		if colon < 1 {
			return p, errCache
		}
		name := strings.ToLower(string(line[:colon]))
		if strings.ContainsAny(name, " \n\t\r") {
			return p, errCache
		}
		a, z := colon+1, len(line)
		for a < z && (line[a] == ' ' || line[a] == '\t') {
			a++
		}
		for z > a && (line[z-1] == ' ' || line[z-1] == '\t') {
			z--
		}
		val := strings.ToLower(string(line[a:z]))
		switch name {
		case "content-type":
			if hasType || !(val == "image/png" || strings.HasPrefix(val, "image/png;")) {
				return p, errCache
			}
			hasType = true
		case "content-encoding":
			if p.coding != "" || (val != "gzip" && val != "br") {
				return p, errCache
			}
			p.coding = val
		case "content-length":
			if p.left != 0 || val != strconv.Itoa(length) {
				return p, errCache
			}
			p.left, p.right = j+a, j+z
		case "content-md5":
			d, e := base64.StdEncoding.DecodeString(string(line[a:z]))
			if e != nil || len(d) != 16 || p.checksum != nil {
				return p, errCache
			}
			p.checksum = d
			mayCopy = false
		case "cache-control":
			for _, word := range strings.Split(val, ",") {
				v := strings.TrimSpace(word)
				if v == "public" {
					p.public = true
				}
				if strings.HasPrefix(v, "private") || v == "no-store" || v == "no-cache" {
					return p, errCache
				}
			}
		case "vary":
			if strings.Contains(val, "*") || strings.Contains(val, "cookie") || strings.Contains(val, "authorization") {
				return p, errCache
			}
			if val != "accept-encoding" || p.variesByEncoding {
				safeTemplate = false
			}
			p.variesByEncoding = true
		case "access-control-allow-origin":
			if val != "*" || p.publicOrigin {
				safeTemplate = false
			}
			p.publicOrigin = true
		case "set-cookie", "www-authenticate", "proxy-authenticate", "location", "authentication-info", "authorization", "cookie", "content-location", "signature", "signature-input", "content-range", "digest", "content-digest", "repr-digest":
			return p, errCache
		}
		j += n + 1
	}
	if !hasType {
		return p, errCache
	}
	p.seedable = p.public && safeTemplate
	p.public = p.seedable && mayCopy
	return p, nil
}
func (p pngInfo) resize(b []byte, n int) []byte {
	if p.left == 0 {
		return bytes.Clone(b)
	}
	out := append(bytes.Clone(b[:p.left]), strconv.Itoa(n)...)
	out = append(out, b[p.right:p.end]...)
	le.PutUint32(out[p.start-4:], uint32(len(out)-p.start))
	for len(out)%4 != 0 {
		out = append(out, 0)
	}
	out = append(out, b[p.aligned:]...)
	le.PutUint32(out, uint32(len(out)-4))
	return out
}
func (p pngInfo) matches(b, raw []byte) bool {
	if p.checksum == nil {
		return true
	}
	a := md5.Sum(b)
	z := md5.Sum(raw)
	return bytes.Equal(a[:], p.checksum) || bytes.Equal(z[:], p.checksum)
}
func unpack(b []byte, coding string) ([]byte, error) {
	if len(b) < 20 || len(b) > maxPayload {
		return nil, errCache
	}
	br := bytes.NewReader(b)
	var r io.Reader
	switch coding {
	case "":
		return b, nil
	case "gzip":
		g, e := gzip.NewReader(br)
		if e != nil {
			return nil, errCache
		}
		defer g.Close()
		g.Multistream(false)
		r = g
	case "br":
		r = brotli.NewReader(br)
	default:
		return nil, errCache
	}
	d, e := io.ReadAll(io.LimitReader(r, maxPayload+1))
	if e != nil || br.Len() != 0 || len(d) > maxPayload {
		return nil, errCache
	}
	return d, nil
}
func validateRaster(b []byte, t target) (int, error) {
	if len(b) < 57 || len(b) > maxPayload || !bytes.HasPrefix(b, pngSig) || int(be.Uint32(b[16:])) != t.edge {
		return 0, errCache
	}
	h := int(be.Uint32(b[20:]))
	if h == 0 || h > 32768 || h%t.edge != 0 || t.edge*h > 4500000 || h/t.edge > 300 || t.strip != (h > t.edge) {
		return 0, errCache
	}
	animation := false
	if e := chunks(b, func(k string, d []byte) error {
		if k == "acTL" {
			animation = true
		}
		return nil
	}); e != nil {
		return 0, errCache
	}
	if animation {
		if t.strip {
			return 0, errCache
		}
		if _, e := checkArt(b, t.edge, 300); e != nil {
			return 0, errCache
		}
	} else if _, e := png.Decode(bytes.NewReader(b)); e != nil {
		return 0, errCache
	}
	return h / t.edge, nil
}
func padPNG(b []byte, n int) ([]byte, error) {
	if len(b) == n {
		return b, nil
	}
	if len(b) < 57 || n > maxPayload || n-len(b) < 12 {
		return nil, errFit
	}
	var out bytes.Buffer
	out.Grow(n)
	out.Write(b[:len(b)-12])
	chunk(&out, "npAD", make([]byte, n-len(b)-12))
	out.Write(b[len(b)-12:])
	return out.Bytes(), nil
}

// A stored DEFLATE block costs five bytes. Padding is a private ancillary
// PNG chunk so that the HTTP response, allocation and metadata remain intact.
func gzipStored(b []byte) []byte {
	out := []byte{0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255}
	for pos := 0; pos < len(b); {
		n := min(len(b)-pos, 65535)
		final := byte(0)
		if pos+n == len(b) {
			final = 1
		}
		out = append(out, final)
		out = le.AppendUint16(out, uint16(n))
		out = le.AppendUint16(out, ^uint16(n))
		out = append(out, b[pos:pos+n]...)
		pos += n
	}
	out = le.AppendUint32(out, crc32.ChecksumIEEE(b))
	return le.AppendUint32(out, uint32(len(b)))
}

// Standard uncompressed Brotli meta-blocks, with a final empty block.
// Check each result against the independent Brotli reader before use.
func brStored(b []byte) []byte {
	out := make([]byte, 0, len(b)+512)
	for i := 0; i < len(b); {
		n := min(len(b)-i, 65536)
		h := uint32(n-1)<<3 | 1<<19
		if i == 0 {
			h <<= 1
		} // one zero bit selects the 16-bit window
		out = append(out, byte(h), byte(h>>8), byte(h>>16))
		out = append(out, b[i:i+n]...)
		i += n
	}
	return append(out, 3)
}
func pack(b []byte, coding string, exact int) ([]byte, error) {
	if len(b) < 57 || len(b) > maxPayload || exact > maxPayload {
		return nil, errFit
	}
	n := exact
	if n > 0 {
		switch coding {
		case "gzip":
			n -= 18 + 5*((n-18+65539)/65540)
		case "br":
			n -= 1 + 3*((n-1+65538)/65539)
		}
		d, e := padPNG(b, n)
		if e != nil {
			return nil, e
		}
		b = d
	}
	var result []byte
	switch coding {
	case "":
		result = b
	case "gzip":
		result = gzipStored(b)
	case "br":
		result = brStored(b)
	default:
		return nil, errCache
	}
	if len(result) > maxPayload || (exact != 0 && exact != len(result)) {
		return nil, errFit
	}
	raw, e := unpack(result, coding)
	if e != nil || !bytes.Equal(raw, b) {
		return nil, errFit
	}
	return result, nil
}
