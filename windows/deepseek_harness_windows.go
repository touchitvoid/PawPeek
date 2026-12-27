package main

import (
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var deepSeekSessionID = regexp.MustCompile("^(?:session-)?[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")

const deepSeekLimit = 1<<53 - 1

type deepSeekHarnessUsage struct {
	key    string
	info   os.FileInfo
	values map[string]float64
}

// Decode only numeric projections. Other rows can contain conversation previews.
type deepSeekRow[T any] struct {
	Ver int
	Seq *int64
	Val T
}

type deepSeekBuckets struct {
	UncachedInputTokens, CacheReadTokens, CacheWriteTokens, OutputTokens *int64
}

type deepSeekPressure struct {
	PressureTokens, ContextWindow, SurfaceTokens, SampledSurfaceTokens *int64
}

func (p deepSeekPressure) used() (int64, bool) {
	if p.PressureTokens == nil || *p.PressureTokens < 0 || *p.PressureTokens > deepSeekLimit {
		return 0, false
	}
	surface, sampled := p.SurfaceTokens, p.SampledSurfaceTokens
	if sampled == nil {
		return *p.PressureTokens, true
	}
	if surface == nil || *surface < 0 || *surface > deepSeekLimit || *sampled < 0 || *sampled > deepSeekLimit {
		return 0, false
	}
	// The native ring accounts for edits and compactions since the last prompt sample.
	projected := max(0, *p.PressureTokens+*surface-*sampled)
	return projected, projected <= deepSeekLimit
}

func (b deepSeekBuckets) total(totals deepSeekBuckets) (int64, bool) {
	var total int64
	limits := [...]*int64{totals.UncachedInputTokens, totals.CacheReadTokens, totals.CacheWriteTokens, totals.OutputTokens}
	for i, n := range [...]*int64{b.UncachedInputTokens, b.CacheReadTokens, b.CacheWriteTokens, b.OutputTokens} {
		if n == nil || *n < 0 || *n > deepSeekLimit || limits[i] == nil || *n > *limits[i] {
			return 0, false
		}
		total += *n
	}
	return total, total <= deepSeekLimit
}

func (u *deepSeekHarnessUsage) read(key string) map[string]float64 {
	if !deepSeekSessionID.MatchString(key) {
		return nil
	}
	root := os.Getenv("DSH_HOME")
	if strings.TrimSpace(root) == "" {
		root = "~/.dsh"
	}
	if root == "~" || strings.HasPrefix(root, "~/") || strings.HasPrefix(root, "~\\") {
		home, err := os.UserHomeDir()
		if err != nil {
			return nil
		}
		root = filepath.Join(home, root[min(len(root), 2):])
	}
	rel := filepath.Join("storages", "session_projcache", "sessions", key+".json")
	file, err := os.Open(filepath.Join(root, rel))
	if err != nil {
		return nil
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < 1 || info.Size() > 4<<20 {
		return nil
	}
	dir, err := os.Open(root)
	if err != nil {
		return nil
	}
	defer dir.Close()
	if base := handlePath(dir); base == "" || !strings.EqualFold(handlePath(file), filepath.Join(base, rel)) {
		return nil
	}
	if u.key == key && u.info != nil && os.SameFile(info, u.info) &&
		info.Size() == u.info.Size() && info.ModTime().Equal(u.info.ModTime()) {
		return u.values
	}
	data := make([]byte, info.Size())
	if _, err := io.ReadFull(file, data); err != nil {
		return nil
	}
	u.key, u.info, u.values = key, info, deepSeekMetrics(data)
	return u.values
}

func deepSeekMetrics(data []byte) map[string]float64 {
	var snapshot struct {
		Version int
		Record  struct {
			Identity struct{ FormatVersion int }
			Rows     struct {
				TokenUsage deepSeekRow[struct {
					Totals deepSeekBuckets
					Last   *struct{ Buckets deepSeekBuckets }
				}]
				ContextPressure deepSeekRow[deepSeekPressure]
				TurnBoundary    deepSeekRow[struct{ LastTurn *int64 }]
			}
		}
	}
	if json.Unmarshal(data, &snapshot) != nil || snapshot.Version != 7 || snapshot.Record.Identity.FormatVersion != 4 {
		return nil
	}
	rows := snapshot.Record.Rows
	usage := rows.TokenUsage
	total, ok := usage.Val.Totals.total(usage.Val.Totals)
	if !ok || usage.Ver < 2 || usage.Ver > 3 || usage.Seq == nil || *usage.Seq < 0 || *usage.Seq > deepSeekLimit {
		return nil
	}
	values := map[string]float64{}
	if total > 0 {
		values["sessionTokens"] = float64(total)
	}
	turn := rows.TurnBoundary
	if n := turn.Val.LastTurn; turn.Ver == 2 && turn.Seq != nil && *turn.Seq == *usage.Seq &&
		n != nil && *n >= 0 && *n <= min(deepSeekLimit, *usage.Seq+1) {
		values["turns"] = float64(*n)
	}
	// The last sample is one request, potentially only part of a turn.
	if usage.Val.Last != nil {
		last := usage.Val.Last.Buckets
		count, ok := last.total(usage.Val.Totals)
		if !ok {
			return nil
		}
		input := count - *last.OutputTokens
		values["input"] = float64(input)
		// Harness also stores zero when the provider omits cache counts.
		if *last.CacheReadTokens > 0 {
			values["cache"] = float64(*last.CacheReadTokens) / float64(input)
		}
	}
	pressure := rows.ContextPressure
	if used, ok := pressure.Val.used(); ok && pressure.Ver >= 5 && pressure.Ver <= 6 && pressure.Seq != nil && *pressure.Seq == *usage.Seq {
		values["contextTokens"] = float64(used)
		if window := pressure.Val.ContextWindow; window != nil && *window > 0 && *window <= deepSeekLimit {
			values["window"] = float64(*window)
			values["context"] = min(1, float64(used)/float64(*window))
		}
	}
	if len(values) == 0 {
		return nil
	}
	return values
}
