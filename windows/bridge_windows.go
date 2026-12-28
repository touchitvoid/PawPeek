package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"

	bundle "pawpeek"
)

type cdpReply struct {
	ID     int
	Result *struct {
		TargetInfos []struct{ TargetID, Type, URL, Subtype string }
		SessionID   string
		FrameTree   struct {
			Frame struct{ ID, URL, ParentID string }
		}
		ExecutionContextID int
		ExceptionDetails   json.RawMessage
		Result             struct{ Value json.RawMessage }
	}
}

type meterPage struct {
	session   string
	context   int
	prefix    string
	installed bool
	key       string
	reader    sessionReader
	harness   deepSeekHarnessUsage
}

type pipeBridge struct {
	installer  *installer
	connection *desktopConnection
	kind       string
	sequence   int
	commands   chan []byte
	replies    chan cdpReply
	done       <-chan struct{}
	pages      map[string]*meterPage
}

func (t *installer) runClient(c *desktopConnection, executable string, status func(string, int)) error {
	kind := desktopKind(executable)
	if kind == "" || kind != c.desktop.kind || !filepath.IsAbs(executable) || len(filepath.VolumeName(executable)) != 2 || !strings.EqualFold(filepath.Ext(executable), ".exe") {
		return errors.New(tr("未检测到客户端"))
	}
	input, commands, err := os.Pipe()
	if err != nil {
		return err
	}
	defer commands.Close()
	syscall.CloseOnExec(syscall.Handle(commands.Fd()))
	replies, output, err := os.Pipe()
	if err != nil {
		input.Close()
		return err
	}
	defer replies.Close()
	syscall.CloseOnExec(syscall.Handle(replies.Fd()))
	cmd, err := startClient(executable, input, output)
	input.Close()
	output.Close()
	if err != nil {
		return err
	}

	// Keep a handle to this child while an update could request its exit.
	pid := uint32(cmd.Process.Pid)
	child, openErr := syscall.OpenProcess(syscall.SYNCHRONIZE, false, pid)
	if openErr == nil {
		defer syscall.CloseHandle(child)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	b := &pipeBridge{
		installer:  t,
		connection: c,
		kind:       kind,
		commands:   make(chan []byte), replies: make(chan cdpReply),
		done: ctx.Done(), pages: make(map[string]*meterPage),
	}
	exited := make(chan error, 1)
	go func() {
		exited <- cmd.Wait()
		cancel()
	}()
	// Keep both ends alive even while paused. A closed pipe can end the client.
	go func() {
		defer cancel()
		b.writeCommands(commands)
	}()
	go func() {
		defer cancel()
		b.readReplies(replies)
	}()
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	connected := false
	previous, previousCount := "", 0
	for {
		message, mounted := "", 0
		if c.enabled.Load() {
			count, ok := b.refresh(t.home)
			switch {
			case !ok:
				message = "调试管道未响应，正在重试"
			case count == 0:
				message = "等待本地 Codex 对话"
			default:
				message, mounted = "已内嵌到 %d 个对话窗口", count
			}
			connected = connected || ok
		} else {
			for id := range b.pages {
				b.detach(id)
			}
		}
		if (message != previous || mounted != previousCount) && ctx.Err() == nil {
			status(message, mounted)
			previous, previousCount = message, mounted
		}
		if connected && c.closeRequested.Swap(false) && c.enabled.Load() && openErr == nil && ctx.Err() == nil {
			if result, err := syscall.WaitForSingleObject(child, 0); err == nil && result == syscall.WAIT_TIMEOUT {
				requestClientClose(pid)
			}
		}
		select {
		case <-b.done:
			var waitErr error
			select {
			case waitErr = <-exited:
			case <-time.After(time.Second):
				status("调试管道已断开，等待客户端退出", 0)
				waitErr = <-exited
			}
			if !connected && c.enabled.Load() {
				return errors.New(desktopText(kind, "未能接入，请先完全退出已打开的 Codex，再重新启动"))
			}
			return waitErr
		case <-c.settingsChanged:
		case <-ticker.C:
		}
	}
}

func startClient(executable string, input, output *os.File) (*exec.Cmd, error) {
	handles := []syscall.Handle{syscall.Handle(input.Fd()), syscall.Handle(output.Fd())}
	for _, handle := range handles {
		if err := syscall.SetHandleInformation(handle, syscall.HANDLE_FLAG_INHERIT, syscall.HANDLE_FLAG_INHERIT); err != nil {
			return nil, err
		}
	}
	cmd := exec.Command(executable, "--remote-debugging-pipe",
		fmt.Sprintf("--remote-debugging-io-pipes=%d,%d", handles[0], handles[1]))
	cmd.SysProcAttr = &syscall.SysProcAttr{AdditionalInheritedHandles: handles}
	for _, entry := range os.Environ() {
		name, _, _ := strings.Cut(entry, "=")
		name = strings.ToUpper(name)
		if (strings.HasPrefix(name, "CODEX_") && name != "CODEX_HOME") ||
			strings.HasPrefix(name, "BROWSER_USE_ACCESS_") || strings.HasPrefix(name, "GIT_CONFIG_") ||
			name == "ELECTRON_RUN_AS_NODE" || name == "NODE_OPTIONS" {
			continue
		}
		cmd.Env = append(cmd.Env, entry)
	}
	return cmd, cmd.Start()
}

func (b *pipeBridge) writeCommands(pipe *os.File) {
	for {
		select {
		case data := <-b.commands:
			if _, err := pipe.Write(data); err != nil {
				return
			}
		case <-b.done:
			return
		}
	}
}

func (b *pipeBridge) readReplies(pipe *os.File) {
	scanner := bufio.NewScanner(pipe)
	scanner.Buffer(nil, 4<<20)
	scanner.Split(func(data []byte, eof bool) (int, []byte, error) {
		if i := bytes.IndexByte(data, 0); i >= 0 {
			return i + 1, data[:i], nil
		}
		return 0, nil, nil
	})
	for scanner.Scan() {
		var reply cdpReply
		if json.Unmarshal(scanner.Bytes(), &reply) != nil || reply.ID == 0 {
			continue
		}
		select {
		case b.replies <- reply:
		case <-b.done:
			return
		}
	}
}

func (b *pipeBridge) call(method, session string, params map[string]any) cdpReply {
	b.sequence++
	request := map[string]any{"id": b.sequence, "method": method, "params": params}
	if session != "" {
		request["sessionId"] = session
	}
	data, err := json.Marshal(request)
	if err != nil {
		return cdpReply{}
	}
	timeout := 3 * time.Second
	if b.sequence == 1 {
		timeout = 20 * time.Second
	}
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case b.commands <- append(data, 0):
	case <-timer.C:
		return cdpReply{}
	case <-b.done:
		return cdpReply{}
	}
	for {
		select {
		case reply := <-b.replies:
			if reply.ID == b.sequence {
				return reply
			}
		case <-timer.C:
			return cdpReply{}
		case <-b.done:
			return cdpReply{}
		}
	}
}

func (b *pipeBridge) pagePrefix(raw string) string {
	var prefix string
	switch b.kind {
	case "codex":
		prefix = "app://-/"
	case "deepseek":
		prefix = "dsh-app://app/"
		if raw != prefix {
			return ""
		}
	case "antigravity":
		const loopback = "http://127.0.0.1:"
		port, path, ok := strings.Cut(strings.TrimPrefix(raw, loopback), "/")
		n, err := strconv.ParseUint(port, 10, 16)
		if !ok || err != nil || n == 0 || (path != "" && !strings.HasPrefix(path, "?") && !strings.HasPrefix(path, "c/")) {
			return ""
		}
		prefix = loopback + strconv.FormatUint(n, 10) + "/"
	}
	if strings.HasPrefix(raw, prefix) {
		return prefix
	}
	return ""
}

func (b *pipeBridge) evaluate(page *meterPage, expression string, value any) bool {
	// Recheck the document inside the isolated world in case navigation raced attachment.
	result := b.call("Runtime.evaluate", page.session, map[string]any{
		"contextId": page.context, "returnByValue": true,
		"expression": `window === window.top && location.href.startsWith("` + page.prefix + `") && (` + expression + ")",
	}).Result
	return result != nil && result.ExceptionDetails == nil &&
		(value == nil || json.Unmarshal(result.Result.Value, value) == nil)
}

func (b *pipeBridge) attach(id, prefix string) *meterPage {
	attach := b.call("Target.attachToTarget", "", map[string]any{"targetId": id, "flatten": true}).Result
	if attach == nil || attach.SessionID == "" {
		return nil
	}
	page := &meterPage{session: attach.SessionID, prefix: prefix}
	b.pages[id] = page
	tree := b.call("Page.getFrameTree", page.session, map[string]any{}).Result
	if tree == nil {
		return nil
	}
	frame := tree.FrameTree.Frame
	if frame.ID == "" || frame.ParentID != "" || !strings.HasPrefix(frame.URL, prefix) {
		return nil
	}
	world := b.call("Page.createIsolatedWorld", page.session, map[string]any{
		"frameId": frame.ID, "worldName": "PawPeek",
	}).Result
	if world == nil || world.ExecutionContextID <= 0 {
		return nil
	}
	page.context = world.ExecutionContextID
	return page
}

func (b *pipeBridge) detach(id string) {
	if page := b.pages[id]; page != nil {
		delete(b.pages, id)
		if page.context != 0 {
			b.evaluate(page, "globalThis.pawPeek?.dispose()", nil)
		}
		b.call("Target.detachFromTarget", "", map[string]any{"sessionId": page.session})
	}
}

func antigravityUsage(key string) *usageStats {
	if !sessionUUID.MatchString(key) || !sqliteAvailable() {
		return nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return nil
	}
	path, err := syscall.BytePtrFromString(filepath.Join(home, ".gemini", "antigravity", "sidecar_data", "usage-monitor", "panel", "data", "trajectory_store.sqlite"))
	if err != nil {
		return nil
	}
	const readOnly, row, transient = 1, 100, ^uintptr(0)
	var db, stmt uintptr
	rc, _, _ := sqlOpen.Call(uintptr(unsafe.Pointer(path)), uintptr(unsafe.Pointer(&db)), readOnly, 0)
	if db != 0 {
		defer sqlClose.Call(db)
	}
	if rc != 0 || db == 0 {
		return nil
	}
	query, _ := syscall.BytePtrFromString(bundle.AntigravityQuery)
	rc, _, _ = sqlPrepare.Call(db, uintptr(unsafe.Pointer(query)), ^uintptr(0), uintptr(unsafe.Pointer(&stmt)), 0)
	if rc != 0 || stmt == 0 {
		return nil
	}
	defer sqlFinalize.Call(stmt)
	value, _ := syscall.BytePtrFromString(key)
	if rc, _, _ = sqlBind.Call(stmt, 1, uintptr(unsafe.Pointer(value)), ^uintptr(0), transient); rc != 0 {
		return nil
	}
	var stats usageStats
	if rc, _, _ = sqlStep.Call(stmt); rc != row || json.Unmarshal([]byte(columnText(stmt, 0)), &stats) != nil {
		return nil
	}
	return &stats
}

func (b *pipeBridge) updatePage(page *meterPage, home string) (mounted, ok bool) {
	if !page.installed {
		if b.kind == "antigravity" {
			var ready bool
			if ok := b.evaluate(page, bundle.HubCheck, &ready); !ok || !ready {
				return false, ok
			}
		}
		if !b.evaluate(page, pulseScript+"("+strconv.Quote(b.kind)+")", &page.installed) || !page.installed {
			return false, false
		}
	}
	for range 2 {
		update := b.installer.updates.Load()
		trigger := "hover"
		if b.installer.popupTrigger.Load() == clickID-hoverID {
			trigger = "click"
		}
		bar := b.connection.visibleBar.Load()
		var data any
		if len(bar.fields) > 0 && page.key != "" {
			switch b.kind {
			case "codex":
				data = page.reader.read(home, page.key)
			case "deepseek":
				data = page.harness.read(page.key)
			case "antigravity":
				data = antigravityUsage(page.key)
			}
		}
		args, err := json.Marshal([]any{page.key, data, update,
			b.installer.appearance.Load(), trigger, b.installer.companions.Load(), bar.fields, bar.styles,
			b.installer.companionScale.Load(), currentLanguage(), b.installer.live2D.Load(), b.installer.liveDisabledMask.Load()})
		var state struct {
			Key     *string
			Mounted bool
			Upgrade string
		}
		if err != nil || !b.evaluate(page, "globalThis.pawPeek.refresh(..."+string(args)+")", &state) || state.Key == nil {
			return false, false
		}
		if update != nil && !update.Busy && state.Upgrade == update.Latest {
			t := b.installer
			t.post(func() {
				// Another window or the installer may have started a check since refresh.
				if b.connection.enabled.Load() && t.updates.Load() == update {
					t.checkUpdates(true)
				}
			})
		}
		changed := *state.Key != page.key
		page.key = *state.Key
		if !changed || len(bar.fields) == 0 {
			return state.Mounted, true
		}
		if page.key == "" {
			break
		}
	}
	return false, true
}

func (b *pipeBridge) refresh(home string) (int, bool) {
	result := b.call("Target.getTargets", "", map[string]any{
		"filter": []map[string]any{{"type": "page"}, {"exclude": true}},
	}).Result
	if result == nil || result.TargetInfos == nil {
		return 0, false
	}
	count := 0
	live := make(map[string]bool)
	for _, target := range result.TargetInfos {
		if !b.connection.enabled.Load() {
			break
		}
		id := target.TargetID
		prefix := b.pagePrefix(target.URL)
		if id == "" || target.Type != "page" || target.Subtype != "" || prefix == "" {
			continue
		}
		live[id] = true
		page := b.pages[id]
		if page != nil && page.prefix != prefix {
			b.detach(id)
			page = nil
		}
		if page == nil {
			page = b.attach(id, prefix)
		}
		if page == nil {
			b.detach(id)
			continue
		}
		if !b.connection.enabled.Load() {
			b.detach(id)
			break
		}
		if mounted, ok := b.updatePage(page, home); !ok {
			b.detach(id)
		} else if mounted {
			count++
		}
	}
	for id := range b.pages {
		if !live[id] {
			b.detach(id)
		}
	}
	return count, true
}
