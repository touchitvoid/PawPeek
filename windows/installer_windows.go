package main

import (
	"errors"
	"io"
	"os"
	"path/filepath"
	"sync/atomic"
	"syscall"
	"time"
	"unicode/utf16"
	"unsafe"
)

// Win32 WNDCLASSW and MSG use native pointer alignment.
type windowClass struct {
	style                              uint32
	proc                               uintptr
	classExtra, windowExtra            int32
	instance, icon, cursor, background uintptr
	menu, name                         *uint16
}

type windowMessage struct {
	window         uintptr
	message        uint32
	wparam, lparam uintptr
	time           uint32
	x, y           int32
	private        uint32
}

func chooseClient(window uintptr) string {
	var system [260]uint16
	n, _, _ := kernel.NewProc("GetSystemDirectoryW").Call(uintptr(unsafe.Pointer(&system[0])), uintptr(len(system)))
	if n == 0 || n >= uintptr(len(system)) {
		showMessage(window, "无法定位系统文件选择器。")
		return ""
	}
	dialog := syscall.NewLazyDLL(filepath.Join(syscall.UTF16ToString(system[:n]), "comdlg32.dll"))
	type openFileName struct {
		size                                     uint32
		owner, instance                          uintptr
		filter, customFilter                     *uint16
		maxCustomFilter, filterIndex             uint32
		file                                     *uint16
		maxFile                                  uint32
		fileTitle                                *uint16
		maxFileTitle                             uint32
		initialDir, title                        *uint16
		flags                                    uint32
		fileOffset, fileExtension                uint16
		defaultExt                               *uint16
		customData, hook, templateName, reserved uintptr
		reservedInt, flagsEx                     uint32
	}
	var path [32768]uint16
	filter := utf16.Encode([]rune("Codex / ChatGPT\x00Codex.exe;ChatGPT.exe\x00\x00"))
	title, _ := syscall.UTF16PtrFromString("选择 Codex 或 ChatGPT 桌面客户端")
	settings := openFileName{owner: window, filter: &filter[0], file: &path[0], maxFile: uint32(len(path)), title: title,
		flags: 0x0208180c} // Explorer, existing file and path, no recent item or current-directory change.
	settings.size = uint32(unsafe.Sizeof(settings))
	if ok, _, _ := dialog.NewProc("GetOpenFileNameW").Call(uintptr(unsafe.Pointer(&settings))); ok != 0 {
		return syscall.UTF16ToString(path[:])
	}
	if code, _, _ := dialog.NewProc("CommDlgExtendedError").Call(); code != 0 {
		showMessage(window, "无法打开文件选择器。")
	}
	return ""
}

const (
	wmLaunch       = 0x8001
	wmDispatch     = 0x8002
	actionID       = 100
	uninstallID    = 101
	chooseID       = 102
	updateID       = 103
	systemID       = 104
	lightID        = 105
	darkID         = 106
	themeKey       = `Software\PawPeek`
	darkBackground = 0x24201e
	updateTimer    = 1
	exitTimer      = 2
)

type installer struct {
	window, path, status, hint, choose, action, remove, update uintptr
	home, shortcut, client, selected, message                  string
	installed, running                                         bool
	enabled                                                    atomic.Bool
	theme                                                      uint32
	darkBrush                                                  uintptr
	appearance                                                 atomic.Value // resolved "light" or "dark" for the pipe
	themeChanged                                               chan struct{}
	dispatch                                                   chan func()
	updates                                                    atomic.Pointer[updateStatus]
	checking, manualUpdate                                     bool
	pending                                                    *downloadedUpdate
	afterExit, applying                                        bool
	permit                                                     io.WriteCloser
	closeRequested                                             atomic.Bool
}

func showMessage(owner uintptr, text string) {
	user.NewProc("MessageBoxW").Call(owner, uintptr(unsafe.Pointer(wide(text))), uintptr(unsafe.Pointer(wide("PawPeek"))), 0x40)
}

var (
	gdi             = syscall.NewLazyDLL("gdi32.dll")
	regGetValue     = syscall.NewLazyDLL("advapi32.dll").NewProc("RegGetValueW")
	shSetValue      = syscall.NewLazyDLL(filepath.Join(os.Getenv("SystemRoot"), "System32", "shlwapi.dll")).NewProc("SHSetValueW")
	dwmSetAttribute = syscall.NewLazyDLL(filepath.Join(os.Getenv("SystemRoot"), "System32", "dwmapi.dll")).NewProc("DwmSetWindowAttribute")
)

func readSetting(key, name string, fallback uint32) uint32 {
	var value uint32
	size := uint32(unsafe.Sizeof(value))
	code, _, _ := regGetValue.Call(
		syscall.HKEY_CURRENT_USER, uintptr(unsafe.Pointer(wide(key))), uintptr(unsafe.Pointer(wide(name))),
		0x10, 0, uintptr(unsafe.Pointer(&value)), uintptr(unsafe.Pointer(&size))) // RRF_RT_REG_DWORD
	if code != 0 {
		return fallback
	}
	return value
}

func (t *installer) applyTheme() {
	appearance := "light"
	var dark int32
	if t.theme == darkID-systemID || (t.theme == 0 && readSetting(
		`Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, "AppsUseLightTheme", 1) == 0) {
		appearance, dark = "dark", 1
	}
	if t.appearance.Load() != appearance {
		t.appearance.Store(appearance)
		if dwmSetAttribute.Find() == nil {
			// DWMWA_USE_IMMERSIVE_DARK_MODE used attribute 19 on older Windows 10.
			if hr, _, _ := dwmSetAttribute.Call(t.window, 20, uintptr(unsafe.Pointer(&dark)), unsafe.Sizeof(dark)); int32(hr) < 0 {
				dwmSetAttribute.Call(t.window, 19, uintptr(unsafe.Pointer(&dark)), unsafe.Sizeof(dark))
			}
		}
		if t.running {
			select {
			case t.themeChanged <- struct{}{}:
			default:
			}
		}
	}
	user.NewProc("RedrawWindow").Call(t.window, 0, 0, 0x85) // invalidate and erase all children
}

func runInstaller(home string, launch bool) error {
	user.NewProc("SetProcessDPIAware").Call()
	hr, _, _ := ole.NewProc("CoInitializeEx").Call(0, 2) // COINIT_APARTMENTTHREADED
	if int32(hr) < 0 {
		return errors.New("无法初始化 Windows 桌面组件。")
	}
	defer ole.NewProc("CoUninitialize").Call()

	path, err := shortcutPath()
	if err != nil {
		return err
	}
	t := &installer{home: home, shortcut: path, dispatch: make(chan func(), 8), themeChanged: make(chan struct{}, 1)}
	t.theme = readSetting(themeKey, "Theme", 0)
	if t.theme > darkID-systemID {
		t.theme = 0
	}
	t.darkBrush, _, _ = gdi.NewProc("CreateSolidBrush").Call(darkBackground)
	if t.darkBrush == 0 {
		return errors.New("无法创建窗口画刷。")
	}
	defer gdi.NewProc("DeleteObject").Call(t.darkBrush)
	instance, _, _ := kernel.NewProc("GetModuleHandleW").Call(0)
	icon, _, _ := user.NewProc("LoadIconW").Call(instance, 1)
	cursor, _, _ := user.NewProc("LoadCursorW").Call(0, 32512)
	class := windowClass{proc: syscall.NewCallback(t.windowProc), instance: instance, name: wide(windowName), icon: icon, cursor: cursor, background: 6}
	if atom, _, _ := user.NewProc("RegisterClassW").Call(uintptr(unsafe.Pointer(&class))); atom == 0 {
		return errors.New("无法注册安装窗口。")
	}

	dpi, _, _ := user.NewProc("GetDpiForSystem").Call()
	scale := func(n int) uintptr { return uintptr((n*int(dpi) + 48) / 96) }
	const style = 0x00ca0000 // caption, system menu, minimize
	var rect struct{ left, top, right, bottom int32 }
	rect.right, rect.bottom = int32(scale(484)), int32(scale(356))
	user.NewProc("AdjustWindowRect").Call(uintptr(unsafe.Pointer(&rect)), style, 0)
	width, height := uintptr(rect.right-rect.left), uintptr(rect.bottom-rect.top)
	screenW, _, _ := user.NewProc("GetSystemMetrics").Call(0)
	screenH, _, _ := user.NewProc("GetSystemMetrics").Call(1)
	create := user.NewProc("CreateWindowExW")
	t.window, _, _ = create.Call(0, uintptr(unsafe.Pointer(class.name)), uintptr(unsafe.Pointer(wide("PawPeek"))),
		style, (screenW-width)/2, (screenH-height)/2, width, height, 0, 0, instance, 0)
	if t.window == 0 {
		return errors.New("无法创建安装窗口。")
	}

	font := func(size int, weight uintptr) uintptr {
		h, _, _ := gdi.NewProc("CreateFontW").Call(-scale(size), 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, 5, 0,
			uintptr(unsafe.Pointer(wide("Microsoft YaHei UI"))))
		return h
	}
	title, body, bold := font(24, 700), font(14, 400), font(15, 600)
	for _, f := range []uintptr{title, body, bold} {
		defer gdi.NewProc("DeleteObject").Call(f)
	}
	defer user.NewProc("DestroyWindow").Call(t.window)
	failed := false
	add := func(kind, label string, flags, id, face uintptr, x, y, w, h int) uintptr {
		handle, _, _ := create.Call(0, uintptr(unsafe.Pointer(wide(kind))), uintptr(unsafe.Pointer(wide(label))),
			0x50000000|flags, scale(x), scale(y), scale(w), scale(h), t.window, id, instance, 0)
		if handle == 0 {
			failed = true
		}
		user.NewProc("SendMessageW").Call(handle, 0x30, face, 0) // WM_SETFONT
		return handle
	}
	const button = 0x1000b // WS_TABSTOP | BS_OWNERDRAW
	logo := add("STATIC", "", 0x43, 0, body, 24, 20, 56, 56)
	bigIcon, _, _ := user.NewProc("LoadImageW").Call(instance, 1, 1, scale(56), scale(56), 0)
	defer user.NewProc("DestroyIcon").Call(bigIcon)
	user.NewProc("SendMessageW").Call(logo, 0x170, bigIcon, 0) // STM_SETICON
	add("STATIC", "PawPeek", 0, 0, title, 94, 18, 236, 34)
	add("STATIC", "趴趴喵 · Codex 用量栏   v"+version, 0, 0, body, 95, 53, 220, 22)
	t.update = add("BUTTON", "检查更新", button, updateID, body, 352, 32, 108, 32)
	add("STATIC", "", 0x10, 0, body, 24, 94, 436, 2)
	add("STATIC", "Codex 客户端", 0, 0, bold, 24, 112, 300, 22)
	t.path = add("STATIC", "", 0x8080, 0, body, 24, 138, 310, 24) // SS_PATHELLIPSIS | SS_NOPREFIX
	t.choose = add("BUTTON", "选择客户端…", button, chooseID, body, 352, 120, 108, 32)
	add("STATIC", "主题", 0, 0, bold, 24, 182, 80, 22)
	add("BUTTON", "跟随系统", button, systemID, body, 120, 176, 124, 32)
	add("BUTTON", "浅色", button, lightID, body, 252, 176, 100, 32)
	add("BUTTON", "深色", button, darkID, body, 360, 176, 100, 32)
	t.status = add("STATIC", "", 0, 0, bold, 24, 230, 436, 23)
	t.hint = add("STATIC", "", 0, 0, body, 24, 257, 436, 38)
	t.remove = add("BUTTON", "从 Codex 卸载", button, uninstallID, body, 24, 296, 134, 38)
	t.action = add("BUTTON", "", button, actionID, bold, 300, 296, 160, 38)
	if failed {
		return errors.New("无法创建安装控件。")
	}
	t.applyTheme()
	t.load()
	if launch && t.installed && t.client != "" {
		t.start()
	} else {
		t.show()
	}
	if repository != "" {
		t.checkUpdates(false)
		user.NewProc("SetTimer").Call(t.window, updateTimer, uintptr(24*time.Hour/time.Millisecond), 0)
	}
	var msg windowMessage
	for {
		result, _, _ := user.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0)
		if int32(result) == -1 {
			return errors.New("读取窗口消息失败。")
		}
		if result == 0 {
			return nil
		}
		if handled, _, _ := user.NewProc("IsDialogMessageW").Call(t.window, uintptr(unsafe.Pointer(&msg))); handled == 0 {
			user.NewProc("TranslateMessage").Call(uintptr(unsafe.Pointer(&msg)))
			user.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&msg)))
		}
	}
}

func setText(handle uintptr, text string) {
	user.NewProc("SetWindowTextW").Call(handle, uintptr(unsafe.Pointer(wide(text))))
}

func (t *installer) load() {
	selected, err := shortcut(t.shortcut, false, "")
	t.installed = err == nil
	t.selected = selected
	t.client = findClient(selected)
	if err != nil && !os.IsNotExist(err) {
		t.show()
		showMessage(t.window, err.Error())
	}
	t.render()
}

func (t *installer) render() {
	path := t.client
	if path == "" {
		path = "未找到客户端，请手动选择"
	}
	status, hint, action := "尚未安装", "安装后，从开始菜单的「Codex (PawPeek)」打开客户端。", "安装到 Codex"
	if t.installed {
		status, hint, action = "已安装", "请先退出原客户端，再从开始菜单「Codex (PawPeek)」启动。", "打开 Codex"
		if t.client == "" {
			hint = "客户端位置已失效，请卸载后重新选择。"
		}
		if t.running {
			status, hint, action = t.message, "关闭此窗口不会中断连接。再次打开 PawPeek 即可管理。", "隐藏用量栏"
			if !t.enabled.Load() {
				status, action = "用量栏已隐藏", "显示用量栏"
			}
		}
	} else if t.running {
		status, hint = "已卸载", "数据栏将移除，连接保留至客户端退出。"
	} else if t.message != "" {
		status = t.message
	}
	if t.applying {
		status, hint = "正在准备更新…", "校验完成后将自动替换并重启 PawPeek。"
		if t.permit != nil {
			status, hint = "正在等待 Codex 正常退出", "如客户端已最小化到系统托盘，请从托盘退出。未退出将取消更新。"
		}
	} else if t.afterExit {
		hint = "Codex 退出后将自动更新 PawPeek。点击「退出时更新」可更改选择。"
	}
	setText(t.path, path)
	setText(t.status, status)
	setText(t.hint, hint)
	setText(t.action, action)
	if t.installed {
		user.NewProc("ShowWindow").Call(t.remove, 5)
	} else {
		user.NewProc("ShowWindow").Call(t.remove, 0)
	}
	if t.installed || t.running {
		user.NewProc("ShowWindow").Call(t.choose, 0)
	} else {
		user.NewProc("ShowWindow").Call(t.choose, 5)
	}
	if t.client == "" && !t.running {
		user.NewProc("EnableWindow").Call(t.action, 0)
	} else {
		user.NewProc("EnableWindow").Call(t.action, 1)
	}
}

func (t *installer) show() {
	user.NewProc("ShowWindow").Call(t.window, 9)
	user.NewProc("SetForegroundWindow").Call(t.window)
}

func (t *installer) post(fn func()) {
	t.dispatch <- fn
	user.NewProc("PostMessageW").Call(t.window, wmDispatch, 0, 0)
}

func (t *installer) windowProc(window, message, wparam, lparam uintptr) uintptr {
	// MessageBox also dispatches messages. Do not attach a different client
	// while the user is choosing whether to close the current one.
	if (message == wmLaunch || message == 0x111) && t.checking && t.pending != nil {
		return 0
	}
	switch message {
	case wmDispatch:
		select {
		case fn := <-t.dispatch:
			fn()
		default:
		}
	case wmLaunch:
		t.show()
		if t.installed && !t.running {
			t.start()
		}
	case 0x113: // WM_TIMER
		if wparam == updateTimer {
			t.checkUpdates(false)
		} else if wparam == exitTimer && t.permit != nil {
			t.updateFailed(errors.New("Codex 尚未退出，已取消本次重启。可以稍后重试。"))
		}
	case 0x1a, 0x31a: // WM_SETTINGCHANGE, WM_THEMECHANGED
		if t.window != 0 && t.theme == 0 {
			t.applyTheme()
		}
	case 0x111: // WM_COMMAND
		switch wparam & 0xffff {
		case actionID:
			if t.client == "" && !t.running {
				break
			}
			if t.installed && t.running {
				t.enabled.Store(!t.enabled.Load())
				t.render()
			} else if t.installed {
				t.start()
			} else if _, err := shortcut(t.shortcut, true, t.selected); err != nil {
				showMessage(window, "无法安装，请检查开始菜单是否已有同名入口。\n"+err.Error())
			} else {
				t.installed = true
				if t.running {
					t.enabled.Store(true)
				}
				t.render()
			}
		case uninstallID:
			if t.installed {
				// Recheck ownership in case another program replaced the shortcut.
				_, err := shortcut(t.shortcut, false, "")
				if err == nil {
					err = os.Remove(t.shortcut)
				}
				if err != nil && !os.IsNotExist(err) {
					showMessage(window, err.Error())
					break
				}
				t.installed = false
				t.enabled.Store(false)
				if !t.running {
					t.message = "已卸载"
					t.selected, t.client = "", findClient("")
				}
				t.render()
			}
		case chooseID:
			if path := chooseClient(window); path != "" {
				client := findClient(path)
				if client == "" {
					showMessage(window, "请选择 Microsoft Store、Program Files 或用户 Programs 目录中的 Codex.exe 或 ChatGPT.exe。")
					break
				}
				t.client, t.selected = client, client
				t.render()
			}
		case systemID, lightID, darkID:
			theme := uint32(wparam&0xffff) - systemID
			if theme != t.theme {
				code, _, _ := shSetValue.Call(syscall.HKEY_CURRENT_USER,
					uintptr(unsafe.Pointer(wide(themeKey))), uintptr(unsafe.Pointer(wide("Theme"))),
					syscall.REG_DWORD, uintptr(unsafe.Pointer(&theme)), unsafe.Sizeof(theme))
				t.theme = theme
				t.applyTheme()
				if code != 0 {
					showMessage(window, "无法保存主题设置，仅本次生效。")
				}
			}
		case updateID:
			t.checkUpdates(true)
		case 2: // IDCANCEL
			user.NewProc("PostMessageW").Call(window, 0x10, 0, 0)
		}
	case 0x10: // WM_CLOSE
		if t.running || t.manualUpdate {
			user.NewProc("ShowWindow").Call(window, 0)
		} else {
			user.NewProc("PostQuitMessage").Call(0)
		}
	case 0x2b: // WM_DRAWITEM
		if lparam != 0 {
			t.drawButton(lparam)
			return 1
		}
	case 0x14: // WM_ERASEBKGND
		if t.appearance.Load() == "dark" {
			var rect [4]int32
			user.NewProc("GetClientRect").Call(window, uintptr(unsafe.Pointer(&rect)))
			user.NewProc("FillRect").Call(wparam, uintptr(unsafe.Pointer(&rect)), t.darkBrush)
			return 1
		}
		result, _, _ := user.NewProc("DefWindowProcW").Call(window, message, wparam, lparam)
		return result
	case 0x135, 0x138: // WM_CTLCOLORBTN, WM_CTLCOLORSTATIC
		if t.appearance.Load() == "dark" {
			gdi.NewProc("SetTextColor").Call(wparam, 0xf6f2ef)
			gdi.NewProc("SetBkColor").Call(wparam, darkBackground)
			return t.darkBrush
		}
		brush, _, _ := user.NewProc("GetSysColorBrush").Call(5)
		return brush
	default:
		result, _, _ := user.NewProc("DefWindowProcW").Call(window, message, wparam, lparam)
		return result
	}
	return 0
}

func (t *installer) drawButton(item uintptr) {
	var button struct {
		kind, id, index, action, state uint32
		window, dc                     uintptr
		rect                           struct{ left, top, right, bottom int32 }
		data                           uintptr
	}
	kernel.NewProc("RtlMoveMemory").Call(uintptr(unsafe.Pointer(&button)), item, unsafe.Sizeof(button))
	dc := button.dc
	bg, fg := uintptr(0xfaf5f4), uintptr(0x50382e)
	dark := t.appearance.Load() == "dark"
	if dark {
		bg, fg = 0x443c38, 0xf6f2ef
	}
	switch button.id {
	case actionID, systemID + t.theme:
		bg, fg = 0xd14f6b, 0xffffff
	case uninstallID:
		bg, fg = 0xededff, 0x3030bb
		if dark {
			bg, fg = 0x322d51, 0xbebaff
		}
	}
	if button.state&4 != 0 { // ODS_DISABLED
		bg, fg = 0xefefef, 0x777777
		if dark {
			bg, fg = 0x37322f, 0xaaa39f
		}
	} else if button.state&1 != 0 { // ODS_SELECTED
		bg, fg = 0xa73d54, 0xffffff
	}
	gdi.NewProc("SaveDC").Call(dc)
	defer gdi.NewProc("RestoreDC").Call(dc, ^uintptr(0))
	for _, id := range []uintptr{18, 8} { // DC_BRUSH, NULL_PEN
		object, _, _ := gdi.NewProc("GetStockObject").Call(id)
		gdi.NewProc("SelectObject").Call(dc, object)
	}
	gdi.NewProc("SetDCBrushColor").Call(dc, bg)
	gdi.NewProc("SetTextColor").Call(dc, fg)
	gdi.NewProc("SetBkMode").Call(dc, 1)
	r := &button.rect
	if dark {
		user.NewProc("FillRect").Call(dc, uintptr(unsafe.Pointer(r)), t.darkBrush)
	}
	radius := uintptr(r.bottom / 2)
	gdi.NewProc("RoundRect").Call(dc, 0, 0, uintptr(r.right), uintptr(r.bottom), radius, radius)
	font, _, _ := user.NewProc("SendMessageW").Call(button.window, 0x31, 0, 0)
	gdi.NewProc("SelectObject").Call(dc, font)
	var text [128]uint16
	n, _, _ := user.NewProc("GetWindowTextW").Call(button.window, uintptr(unsafe.Pointer(&text[0])), uintptr(len(text)))
	user.NewProc("DrawTextW").Call(dc, uintptr(unsafe.Pointer(&text[0])), n, uintptr(unsafe.Pointer(r)), 0x25)
	if button.state&0x10 != 0 && button.state&0x200 == 0 { // ODS_FOCUS
		user.NewProc("DrawFocusRect").Call(dc, uintptr(unsafe.Pointer(r)))
	}
}

func (t *installer) start() {
	client := findClient(t.selected)
	if client == "" {
		t.client = ""
		t.render()
		t.show()
		return
	}
	t.client, t.running, t.message = client, true, "正在打开 Codex…"
	t.enabled.Store(true)
	t.render()
	go func() {
		err := t.runClient(client, func(status string) {
			t.post(func() {
				if t.installed && t.enabled.Load() && status != "已暂停显示" {
					t.message = status
					t.render()
				}
			})
		})
		t.post(func() {
			t.running = false
			t.closeRequested.Store(false)
			if t.applying && t.permit == nil {
				return // The client exited during preparation. Restart PawPeek only.
			}
			if t.permit != nil {
				if err != nil {
					t.updateFailed(err)
				} else {
					t.restart("reconnect")
				}
				return
			}
			if t.afterExit {
				t.afterExit = false
				if err == nil {
					t.applyUpdate(false)
					return
				}
				setText(t.update, "重启并更新")
			}
			if !t.installed {
				t.message = "已卸载"
				t.selected, t.client = "", findClient("")
			}
			t.render()
			if err != nil && t.installed {
				t.show()
				showMessage(t.window, err.Error())
			} else {
				t.quitIfIdle()
			}
		})
	}()
}

func (t *installer) quitIfIdle() {
	if !t.running && !t.manualUpdate {
		if visible, _, _ := user.NewProc("IsWindowVisible").Call(t.window); visible == 0 {
			user.NewProc("PostQuitMessage").Call(0)
		}
	}
}

// All entry points run on the window thread. The pipe reads immutable snapshots.
func (t *installer) checkUpdates(manual bool) {
	if t.checking || (t.pending != nil && !manual) {
		return
	}
	t.checking, t.manualUpdate = true, manual
	if update := t.updates.Load(); update != nil {
		t.updates.Store(&updateStatus{Current: version, Latest: update.Latest, Busy: true})
	}
	user.NewProc("EnableWindow").Call(t.update, 0)
	if t.pending != nil {
		t.askUpdate()
		return
	}
	setText(t.update, "检查中…")
	go func() {
		pending, err := t.checkForUpdates(manual)
		t.post(func() {
			if pending != nil {
				t.pending = pending
				t.askUpdate()
				return
			}
			if manual && (err != nil || t.updates.Load() == nil) {
				message := "已是最新版本 " + version
				if err != nil {
					message = err.Error()
				}
				t.show()
				showMessage(t.window, message)
			}
			t.finishCheck()
		})
	}()
}

func (t *installer) finishCheck() {
	t.checking, t.manualUpdate = false, false
	label := "检查更新"
	if update := t.updates.Load(); update != nil {
		t.updates.Store(&updateStatus{Current: version, Latest: update.Latest})
		label = "发现新版"
	}
	if t.pending != nil {
		label = "重启并更新"
		if t.afterExit {
			label = "退出时更新"
		}
	}
	setText(t.update, label)
	user.NewProc("EnableWindow").Call(t.update, 1)
	t.quitIfIdle()
}
