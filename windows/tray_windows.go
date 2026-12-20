package main

import (
	"errors"
	"path/filepath"
	"strings"
	"sync/atomic"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

const (
	wmTray     = 0x8001
	wmDispatch = 0x8002
	nimAdd     = 0
	nimModify  = 1
	nimDelete  = 2
)

// Win32 WNDCLASSW, MSG and NOTIFYICONDATAW use native pointer alignment.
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

type notifyIcon struct {
	size                uint32
	window              uintptr
	id, flags, callback uint32
	icon                uintptr
	tip                 [128]uint16
	state, mask         uint32
	info                [256]uint16
	timeout             uint32
	infoTitle           [64]uint16
	infoFlags           uint32
	guid                [16]byte
	balloonIcon         uintptr
}

type tray struct {
	icon                 notifyIcon
	taskbarCreated       uintptr
	home, status, update string
	running, menuOpen    bool
	enabled              atomic.Bool
	dispatch             chan func()
}

func showMessage(owner uintptr, text string) {
	msg, _ := syscall.UTF16PtrFromString(text)
	title, _ := syscall.UTF16PtrFromString(trayTitle)
	trayUser.NewProc("MessageBoxW").Call(owner, uintptr(unsafe.Pointer(msg)), uintptr(unsafe.Pointer(title)), 0x40)
}

func runTray(home string) error {
	t := &tray{home: home, status: "正在启动", dispatch: make(chan func(), 8)}
	t.enabled.Store(true)
	instance, _, _ := trayKernel.NewProc("GetModuleHandleW").Call(0)
	className, _ := syscall.UTF16PtrFromString("PawPeek.TrayWindow")
	class := windowClass{proc: syscall.NewCallback(t.windowProc), instance: instance, name: className}
	if atom, _, _ := trayUser.NewProc("RegisterClassW").Call(uintptr(unsafe.Pointer(&class))); atom == 0 {
		return errors.New("无法注册通知窗口")
	}
	window, _, _ := trayUser.NewProc("CreateWindowExW").Call(0, uintptr(unsafe.Pointer(className)), 0, 0, 0, 0, 0, 0, 0, 0, instance, 0)
	if window == 0 {
		return errors.New("无法创建通知窗口")
	}
	defer trayUser.NewProc("DestroyWindow").Call(window)
	restart, _ := syscall.UTF16PtrFromString("TaskbarCreated")
	t.taskbarCreated, _, _ = trayUser.NewProc("RegisterWindowMessageW").Call(uintptr(unsafe.Pointer(restart)))
	icon, _, _ := trayUser.NewProc("LoadIconW").Call(instance, 1)
	if icon == 0 {
		icon, _, _ = trayUser.NewProc("LoadIconW").Call(0, 32512)
	}
	t.icon = notifyIcon{size: uint32(unsafe.Sizeof(t.icon)), window: window, id: 1, flags: 7, callback: wmTray, icon: icon}
	if !t.notify(nimAdd) {
		return errors.New("无法添加通知区域图标")
	}
	defer t.notify(nimDelete)
	go t.checkUpdates(false)
	t.start("")
	var msg windowMessage
	for {
		result, _, _ := trayUser.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0)
		if int32(result) == -1 {
			return errors.New("读取窗口消息失败")
		}
		if result == 0 {
			return nil
		}
		trayUser.NewProc("TranslateMessage").Call(uintptr(unsafe.Pointer(&msg)))
		trayUser.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&msg)))
	}
}

func (t *tray) notify(action uintptr) bool {
	tip, _ := syscall.UTF16FromString(trayTitle + " · " + t.status)
	copy(t.icon.tip[:127], tip)
	result, _, _ := trayShell.NewProc("Shell_NotifyIconW").Call(action, uintptr(unsafe.Pointer(&t.icon)))
	return result != 0
}

func (t *tray) post(fn func()) {
	t.dispatch <- fn
	trayUser.NewProc("PostMessageW").Call(t.icon.window, wmDispatch, 0, 0)
}

func (t *tray) windowProc(window, message, wparam, lparam uintptr) uintptr {
	switch message {
	case wmDispatch:
		select {
		case fn := <-t.dispatch:
			fn()
		default:
		}
	case wmTray:
		if !t.menuOpen && (lparam == 0x202 || lparam == 0x205) { // left or right button up
			t.menuOpen = true
			t.menu()
			t.menuOpen = false
		}
	case 0x10: // WM_CLOSE
		if !t.running {
			trayUser.NewProc("PostQuitMessage").Call(0)
		}
	default:
		if t.taskbarCreated != 0 && message == t.taskbarCreated {
			t.notify(nimAdd)
			return 0
		}
		result, _, _ := trayUser.NewProc("DefWindowProcW").Call(window, message, wparam, lparam)
		return result
	}
	return 0
}

func (t *tray) start(selected string) {
	if t.running {
		return
	}
	path := findClient(selected)
	if path == "" {
		t.status = "未找到客户端，请选择安装路径"
		t.notify(nimModify)
		showMessage(t.icon.window, "未找到受支持的客户端。请从托盘选择 Microsoft Store、Program Files 或用户 Programs 目录中安装的 Codex.exe 或 ChatGPT.exe。")
		return
	}
	t.running = true
	t.status = "正在接入 " + filepath.Base(path)
	t.notify(nimModify)
	go func() {
		err := runClient(path, t.home, func(status string) {
			t.post(func() {
				t.status = status
				t.notify(nimModify)
			})
		}, t.enabled.Load)
		t.post(func() {
			t.running = false
			t.status = "客户端已退出"
			if err != nil {
				t.status = "接入失败，请重试"
			}
			t.notify(nimModify)
			if err != nil {
				showMessage(t.icon.window, err.Error())
			}
		})
	}()
}

func (t *tray) checkUpdates(manual bool) {
	message, err := checkForUpdates(manual)
	if manual {
		if err != nil {
			message = err.Error()
		}
		if message != "" {
			t.post(func() { showMessage(t.icon.window, message) })
		}
	} else if err == nil && message != "" {
		t.post(func() { t.update = message })
	}
}

func (t *tray) menu() {
	const (
		disabled  = 1
		separator = 0x800
		start     = 1
		choose    = 2
		toggle    = 3
		update    = 4
		quit      = 5
	)
	window := t.icon.window
	menu, _, _ := trayUser.NewProc("CreatePopupMenu").Call()
	if menu == 0 {
		return
	}
	defer trayUser.NewProc("DestroyMenu").Call(menu)
	add := func(flags, id uintptr, label string) {
		text, _ := syscall.UTF16PtrFromString(strings.ReplaceAll(label, "&", "&&"))
		trayUser.NewProc("AppendMenuW").Call(menu, flags, id, uintptr(unsafe.Pointer(text)))
	}
	add(disabled, 0, trayTitle+" "+version)
	add(disabled, 0, t.status)
	add(separator, 0, "")
	if !t.running {
		add(0, start, "打开客户端并接入")
		add(0, choose, "选择客户端…")
	} else if t.enabled.Load() {
		add(0, toggle, "暂停显示数据栏")
	} else {
		add(0, toggle, "显示数据栏")
	}
	if t.update != "" {
		add(disabled, 0, t.update)
	}
	add(0, update, "检查更新…")
	add(separator, 0, "")
	if t.running {
		add(disabled, 0, "关闭客户端后可退出 PawPeek")
	} else {
		add(0, quit, "退出 PawPeek")
	}

	var point struct{ x, y int32 }
	trayUser.NewProc("GetCursorPos").Call(uintptr(unsafe.Pointer(&point)))
	trayUser.NewProc("SetForegroundWindow").Call(window)
	id, _, _ := trayUser.NewProc("TrackPopupMenu").Call(menu, 0x182, uintptr(point.x), uintptr(point.y), 0, window, 0)
	trayUser.NewProc("PostMessageW").Call(window, 0, 0, 0)
	switch id {
	case start:
		t.start("")
	case choose:
		if path := chooseClient(window); path != "" {
			t.start(path)
		}
	case toggle:
		t.enabled.Store(!t.enabled.Load())
	case update:
		go t.checkUpdates(true)
	case quit:
		if !t.running {
			trayUser.NewProc("PostQuitMessage").Call(0)
		}
	}
}

func chooseClient(window uintptr) string {
	var system [260]uint16
	n, _, _ := trayKernel.NewProc("GetSystemDirectoryW").Call(uintptr(unsafe.Pointer(&system[0])), uintptr(len(system)))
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
