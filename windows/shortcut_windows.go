package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"
)

var ole = syscall.NewLazyDLL("ole32.dll")

type comObject struct{ table *[21]uintptr }

// Keep Go pointers passed through the COM vtable alive until the call returns.
//
//go:uintptrescapes
func (obj *comObject) call(index int, args ...uintptr) bool {
	args = append([]uintptr{uintptr(unsafe.Pointer(obj))}, args...)
	hr, _, _ := syscall.SyscallN(obj.table[index], args...)
	return int32(hr) >= 0
}

func programsPath() (string, error) {
	var dir [260]uint16
	// CSIDL_PROGRAMS, current user's Start menu.
	hr, _, _ := shell.NewProc("SHGetFolderPathW").Call(0, 2, 0, 0, uintptr(unsafe.Pointer(&dir[0])))
	if hr != 0 {
		return "", errors.New(tr("无法定位开始菜单。"))
	}
	return syscall.UTF16ToString(dir[:]), nil
}

func (t *installer) shortcutPath(c *desktopConnection) string {
	return filepath.Join(t.programs, c.desktop.name+" (PawPeek).lnk")
}

func (app desktopApp) launchArg() string {
	return "--launch-" + app.kind
}

// The shortcut is the only installation state. An empty selection follows client upgrades.
func (t *installer) shortcut(c *desktopConnection, create bool) (string, error) {
	path := t.shortcutPath(c)
	launchArg := c.desktop.launchArg()
	// Keep the original Codex ownership marker across language changes and upgrades.
	linkDescription := "使用 PawPeek 打开 " + c.desktop.name
	clsid := syscall.GUID{Data1: 0x00021401, Data4: [8]byte{0xc0, 0, 0, 0, 0, 0, 0, 0x46}}
	iidLink := syscall.GUID{Data1: 0x000214f9, Data4: clsid.Data4}
	iidFile := syscall.GUID{Data1: 0x0000010b, Data4: clsid.Data4}
	var link, file *comObject
	hr, _, _ := ole.NewProc("CoCreateInstance").Call(uintptr(unsafe.Pointer(&clsid)), 0, 1,
		uintptr(unsafe.Pointer(&iidLink)), uintptr(unsafe.Pointer(&link)))
	if int32(hr) < 0 {
		return "", errors.New(tr("无法初始化快捷方式。"))
	}
	defer link.call(2)
	if !link.call(0, uintptr(unsafe.Pointer(&iidFile)), uintptr(unsafe.Pointer(&file))) {
		return "", errors.New(tr("无法访问快捷方式。"))
	}
	defer file.call(2)
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	if create {
		args := launchArg
		if c.selected != "" {
			args += ` "` + c.selected + `"`
		}
		// Save to a private directory, then move without replacing any existing entry.
		dir, err := os.MkdirTemp(filepath.Dir(path), ".pawpeek-")
		if err != nil {
			return "", err
		}
		defer os.Remove(dir)
		temp := filepath.Join(dir, filepath.Base(path))
		defer os.Remove(temp)
		if !link.call(20, uintptr(unsafe.Pointer(wide(exe)))) || // IShellLinkW.SetPath
			!link.call(7, uintptr(unsafe.Pointer(wide(linkDescription)))) ||
			!link.call(11, uintptr(unsafe.Pointer(wide(args)))) ||
			!file.call(6, uintptr(unsafe.Pointer(wide(temp))), 1) { // IPersistFile.Save
			return "", errors.New(tr("无法创建开始菜单快捷方式。"))
		}
		return c.selected, syscall.MoveFile(wide(temp), wide(path))
	}
	info, err := os.Lstat(path)
	if err != nil {
		return "", err
	}
	var description [128]uint16
	var target, args [32768]uint16
	if info.Mode().IsRegular() && file.call(5, uintptr(unsafe.Pointer(wide(path))), 0) &&
		link.call(3, uintptr(unsafe.Pointer(&target[0])), uintptr(len(target)), 0, 0) &&
		strings.EqualFold(syscall.UTF16ToString(target[:]), exe) &&
		link.call(6, uintptr(unsafe.Pointer(&description[0])), uintptr(len(description))) &&
		syscall.UTF16ToString(description[:]) == linkDescription &&
		link.call(10, uintptr(unsafe.Pointer(&args[0])), uintptr(len(args))) {
		value := syscall.UTF16ToString(args[:])
		if value == launchArg {
			return "", nil
		}
		if arg, ok := strings.CutPrefix(value, launchArg+` "`); ok {
			selected, quoted := strings.CutSuffix(arg, `"`)
			if quoted && filepath.IsAbs(selected) && !strings.Contains(selected, `"`) {
				return selected, nil
			}
		}
	}
	return "", errors.New(tr("开始菜单中已有同名快捷方式，无法确认归属。请先移走该快捷方式。"))
}
