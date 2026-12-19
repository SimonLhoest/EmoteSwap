package main

import (
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

func TestTravelRender(t *testing.T) {
	plan := os.Getenv("ES_TEST_TRAVEL")
	if plan == "" {
		t.Skip("Optional pack not supplied")
	}
	l, _, _ := loadFixture(t)
	total, motion, still, compact, full := 0, 0, 0, 0, 0
	for k, r := range l.Images {
		job, e := prepare(r)
		must(t, e)
		for _, w := range widths {
			for _, kind := range []string{"_f", "_anim_f"} {
				path := filepath.Join(plan, "all", "fixtures", k+"-"+strconv.Itoa(w)+kind+".png.gz")
				orig, e := os.ReadFile(path)
				if e != nil && kind == "_anim_f" {
					continue
				}
				must(t, e)
				key := testKey(k, w, kind == "_anim_f")
				src, e := checkedEntry(key, orig, testMeta(orig, "gzip"))
				if e != nil {
					t.Fatal(k, w, e)
				}
				total++
				for _, budget := range []int{0, len(orig)} {
					data, info, e := job.render(w, src.shape, "gzip", budget)
					if e != nil {
						t.Errorf("Could not fit %s %d %s %d %v", k, w, kind, budget, e)
						continue
					}
					dest, e := checkedEntry(key, data, testMeta(data, "gzip"))
					if e != nil || dest.shape != src.shape {
						t.Fatal(k, w, kind, "rendered shape", e)
					}
					if budget != 0 {
						if info.Motion {
							motion++
						}
						if info.StillFallback {
							still++
						}
						if info.Compact {
							compact++
						}
					} else {
						if info.Motion {
							full++
						}
						if info.StillFallback || info.Compact {
							t.Fatal("unexpected fallback")
						}
						if src.shape == 1 {
							raw, e := unpack(data, "gzip")
							must(t, e)
							d, e := checkArt(raw, w, 300)
							must(t, e)
							if len(d) != len(job.raw.Delays) || sumMS(d) != sumMS(job.raw.Delays) {
								t.Fatal("Changed timing")
							}
						}
					}
				}
			}
		}
	}
	t.Logf("%d native asset variants. Variable storage retained %d animations. Fixed-size storage retained %d moving, %d still fallbacks, %d palette-reduced.", total, full, motion, still, compact)
}
