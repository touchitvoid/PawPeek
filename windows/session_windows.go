package main

import (
	"encoding/json"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	stateName   = regexp.MustCompile("^state_([0-9]+)\\.sqlite$")
	sessionUUID = regexp.MustCompile("(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

	sqlite      = syscall.NewLazyDLL(filepath.Join(os.Getenv("SystemRoot"), "System32", "winsqlite3.dll"))
	sqlOpen     = sqlite.NewProc("sqlite3_open_v2")
	sqlClose    = sqlite.NewProc("sqlite3_close")
	sqlPrepare  = sqlite.NewProc("sqlite3_prepare_v2")
	sqlBind     = sqlite.NewProc("sqlite3_bind_text")
	sqlStep     = sqlite.NewProc("sqlite3_step")
	sqlFinalize = sqlite.NewProc("sqlite3_finalize")
	sqlText     = sqlite.NewProc("sqlite3_column_text")
	sqlBytes    = sqlite.NewProc("sqlite3_column_bytes")
	copyColumn  = syscall.NewLazyDLL("kernel32.dll").NewProc("RtlMoveMemory")
	finalPath   = syscall.NewLazyDLL("kernel32.dll").NewProc("GetFinalPathNameByHandleW")
)

func sqliteAvailable() bool {
	if !filepath.IsAbs(sqlite.Name) {
		return false
	}
	for _, proc := range []*syscall.LazyProc{sqlOpen, sqlClose, sqlPrepare, sqlBind, sqlStep, sqlFinalize, sqlText, sqlBytes, copyColumn, finalPath} {
		if proc.Find() != nil {
			return false
		}
	}
	return true
}

func columnText(stmt, column uintptr) string {
	text, _, _ := sqlText.Call(stmt, column)
	size, _, _ := sqlBytes.Call(stmt, column)
	if text == 0 || size == 0 || size > 4*32768 {
		return ""
	}
	// Copy before stepping again, when SQLite invalidates its column buffers.
	buf := make([]byte, size)
	copyColumn.Call(uintptr(unsafe.Pointer(&buf[0])), text, size)
	return string(buf)
}

type session struct {
	id, path string
	tokens   int64
}

func findSession(home, key string) session {
	if key == "" || key == "ChatGPT" || key == "Codex" || !sqliteAvailable() {
		return session{}
	}
	files, err := os.ReadDir(home)
	if err != nil {
		return session{}
	}
	var state string
	var version uint64
	for _, file := range files {
		if match := stateName.FindStringSubmatch(file.Name()); match != nil && file.Type().IsRegular() {
			n, err := strconv.ParseUint(match[1], 10, 64)
			if err == nil && (state == "" || n > version) {
				state, version = file.Name(), n
			}
		}
	}
	if state == "" {
		return session{}
	}

	const readOnly, row, done = 1, 100, 101
	path, err := syscall.BytePtrFromString(filepath.Join(home, state))
	if err != nil {
		return session{}
	}
	var db, stmt uintptr
	rc, _, _ := sqlOpen.Call(uintptr(unsafe.Pointer(path)), uintptr(unsafe.Pointer(&db)), readOnly, 0)
	if db != 0 {
		defer sqlClose.Call(db)
	}
	if rc != 0 || db == 0 {
		return session{}
	}
	match := "(name = ?1 OR (coalesce(name, '') = '' AND title = ?1))"
	if sessionUUID.MatchString(key) {
		match = "id = ?1"
	}
	// Older indexes may not have a tokens_used column.
	for _, tokens := range []string{"tokens_used", "0"} {
		query, _ := syscall.BytePtrFromString("SELECT id, rollout_path, " + tokens + " FROM threads WHERE archived = 0 AND " + match + " LIMIT 2")
		rc, _, _ = sqlPrepare.Call(db, uintptr(unsafe.Pointer(query)), ^uintptr(0), uintptr(unsafe.Pointer(&stmt)), 0)
		if rc == 0 {
			break
		}
	}
	if rc != 0 || stmt == 0 {
		return session{}
	}
	defer sqlFinalize.Call(stmt)
	value, err := syscall.BytePtrFromString(key)
	if err != nil {
		return session{}
	}
	const transient = ^uintptr(0)
	rc, _, _ = sqlBind.Call(stmt, 1, uintptr(unsafe.Pointer(value)), ^uintptr(0), transient)
	if rc != 0 {
		return session{}
	}
	if rc, _, _ = sqlStep.Call(stmt); rc != row {
		return session{}
	}
	s := session{id: columnText(stmt, 0), path: columnText(stmt, 1)}
	if tokens, err := strconv.ParseInt(columnText(stmt, 2), 10, 64); err == nil && tokens > 0 {
		s.tokens = tokens
	}
	if rc, _, _ = sqlStep.Call(stmt); rc != done || !sessionUUID.MatchString(s.id) {
		return session{}
	}
	return s
}

func sessionPath(path string) string {
	path = filepath.FromSlash(path)
	if len(path) >= 8 && strings.EqualFold(path[:8], "\\\\?\\UNC\\") {
		return "\\\\" + path[8:]
	}
	return strings.TrimPrefix(path, "\\\\?\\")
}

func (s session) validPath(root, path string) bool {
	if root == "" || path == "" || !filepath.IsAbs(path) {
		return false
	}
	rel, err := filepath.Rel(root, path)
	if err != nil || !filepath.IsLocal(rel) || filepath.Ext(rel) != ".jsonl" {
		return false
	}
	name, suffix, resumed := strings.Cut(strings.TrimSuffix(filepath.Base(rel), ".jsonl"), "_")
	return (name == s.id || strings.HasSuffix(name, "-"+s.id)) && (!resumed || sessionUUID.MatchString(suffix))
}

func handlePath(file *os.File) string {
	buf := make([]uint16, 512)
	for {
		n, _, _ := finalPath.Call(file.Fd(), uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)), 0)
		if n == 0 || n > 32768 {
			return ""
		}
		if n < uintptr(len(buf)) {
			return sessionPath(syscall.UTF16ToString(buf[:n]))
		}
		buf = make([]uint16, n+1)
	}
}

type historyBase struct {
	Thread string `json:"thread_id"`
	End    int64  `json:"end_byte_offset"`
}

func (s session) historyBase(file *os.File, end int64) (historyBase, bool) {
	var meta struct {
		Type    string
		Payload struct {
			ID   string
			Base historyBase `json:"history_base"`
		}
	}
	reader := io.NewSectionReader(file, 0, min(end, maxLogLine))
	err := json.NewDecoder(reader).Decode(&meta)
	return meta.Payload.Base, err == nil && meta.Type == "session_meta" && meta.Payload.ID == s.id
}

func (s session) history(root string, file *os.File) usage {
	_, current, resumed := strings.Cut(strings.TrimSuffix(filepath.Base(s.path), ".jsonl"), "_")
	if !resumed {
		return usage{}
	}
	base, ok := s.historyBase(file, maxLogLine)
	if !ok || base.End <= 0 || !sessionUUID.MatchString(base.Thread) {
		return usage{}
	}
	paths := make(map[string]string)
	const pair = "[0-9][0-9]"
	matches, _ := fs.Glob(os.DirFS(root), pair+pair+"/"+pair+"/"+pair+"/*"+s.id+"*.jsonl")
	for _, name := range matches {
		path := filepath.Join(root, name)
		if !s.validPath(root, path) {
			continue
		}
		_, id, resumed := strings.Cut(strings.TrimSuffix(filepath.Base(path), ".jsonl"), "_")
		if !resumed {
			id = s.id
		}
		paths[id] = path
	}
	delete(paths, current)
	// Follow only inherited byte ranges. A parent may have continued independently.
	var counts usage
	for base.End > 0 && paths[base.Thread] != "" {
		path := paths[base.Thread]
		delete(paths, base.Thread)
		parent, err := os.Open(path)
		if err != nil {
			break
		}
		info, err := parent.Stat()
		if err != nil || !info.Mode().IsRegular() || !strings.EqualFold(handlePath(parent), path) {
			parent.Close()
			break
		}
		end := min(info.Size(), base.End)
		base, ok = s.historyBase(parent, end)
		if !ok {
			parent.Close()
			break
		}
		log := usageLog{usage: counts, usageFrom: end}
		err = log.advance(parent, end, s.id)
		parent.Close()
		counts = log.usage
		if err != nil {
			break
		}
	}
	return counts
}

type sessionReader struct {
	home, key  string
	nextLookup time.Time
	source     session
	tokens     int64
	info       os.FileInfo
	log        usageLog
}

func (r *sessionReader) read(home, key string) any {
	if home == "" || key == "" {
		*r = sessionReader{}
		return nil
	}
	if r.home != home || r.key != key || !time.Now().Before(r.nextLookup) {
		source := findSession(home, key)
		changed := source.id != r.source.id || home != r.home
		if changed {
			r.tokens = 0
		}
		if changed || source.path != r.source.path {
			r.info = nil
			r.log = usageLog{}
		}
		r.home, r.key, r.source = home, key, source
		delay := 5 * time.Second
		if source.id == "" {
			delay = time.Second
		}
		r.nextLookup = time.Now().Add(delay)
	}
	s := r.source
	if s.id == "" {
		return nil
	}
	root, err := filepath.Abs(filepath.Join(home, "sessions"))
	if err != nil || !s.validPath(sessionPath(root), sessionPath(s.path)) {
		return nil
	}
	tokens := max(s.tokens, r.tokens)
	file, err := os.Open(s.path)
	if err != nil {
		if os.IsNotExist(err) && tokens > 0 {
			r.info = nil
			r.tokens = tokens
			return usageStats{SessionTokens: &tokens}
		}
		return nil
	}
	defer file.Close()
	dir, err := os.Open(root)
	if err != nil {
		return nil
	}
	defer dir.Close()
	// Validate the open handles as well, including junctions replaced between polls.
	root = handlePath(dir)
	if !s.validPath(root, handlePath(file)) {
		return nil
	}
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		return nil
	}
	if r.info == nil || !os.SameFile(r.info, info) || r.log.offset > info.Size() {
		offset, err := usageOffset(file, info.Size())
		if err != nil {
			return nil
		}
		r.log = usageLog{usage: s.history(root, file), usageFrom: offset}
		r.info = info
	}
	if r.log.advance(file, info.Size(), s.id) != nil {
		return nil
	}
	// The log needs its raw counter to identify repeated token_count events.
	stats := r.log.usageStats
	if stats.SessionTokens != nil {
		tokens = max(tokens, *stats.SessionTokens)
	}
	if tokens > 0 {
		r.tokens = tokens
		stats.SessionTokens = &tokens
	}
	return stats
}
