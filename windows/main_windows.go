package main

import (
	"bytes"
	"fmt"
	"image"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/image/webp"
	bundle "pawpeek"
)

const (
	windowName  = "PawPeek.Installer"
	codexFamily = "OpenAI.Codex_2p2nqsd0c76g0"
)

var (
	kernel = syscall.NewLazyDLL("kernel32.dll")
	shell  = syscall.NewLazyDLL("shell32.dll")
	user   = syscall.NewLazyDLL("user32.dll")
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--self-check" {
		for _, lang := range languageOptions[2:] {
			if translations[lang.code]["语言"] == "" {
				fmt.Fprintln(os.Stderr, "Missing translations:", lang.code)
				os.Exit(1)
			}
		}
		for _, name := range append(companionNames[:], "Doubao", "Seed") {
			if name != "GPT" && name != "豆包" && !strings.Contains(pulseScript, "function rig"+name+"(") {
				fmt.Fprintln(os.Stderr, "Missing Live2D rig:", name)
				os.Exit(1)
			}
		}
		_, iconErr := companionIcon(28)
		size := image.Pt(288, 46)
		_, artErr := companionPreviews(size, bundle.CompanionArt)
		_, droolErr := companionPreviews(size, bundle.DroolArt)
		_, dragonErr := webp.Decode(bytes.NewReader(bundle.GPTDragon))
		if iconErr != nil || artErr != nil || droolErr != nil || dragonErr != nil || appName == "" || !stableVersion.MatchString(version) ||
			!strings.Contains(pulseScript, "function installPulse(") ||
			!strings.Contains(pulseScript, "class PulseHistory") ||
			!strings.Contains(pulseScript, "function liveCompanions(") ||
			!strings.Contains(pulseScript, "function dragonRig(") ||
			!strings.Contains(pulseScript, "function dragonCut(") ||
			!strings.Contains(pulseScript, "function renderPulse(") ||
			!strings.Contains(pulseScript, "data:image/webp;base64,UklGR") ||
			!sqliteAvailable() {
			fmt.Fprintln(os.Stderr, tr("PawPeek 自检失败，请检查版本、内嵌组件和系统 SQLite。"))
			os.Exit(1)
		}
		return
	}

	runtime.LockOSThread()
	launch := len(os.Args) > 1 && os.Args[1] == launchArg
	name, _ := syscall.UTF16PtrFromString(`Local\io.github.touchitvoid.PawPeek`)
	mutex, _, err := kernel.NewProc("CreateMutexW").Call(0, 0, uintptr(unsafe.Pointer(name)))
	if mutex == 0 {
		showMessage(0, tr("无法创建单实例锁。"))
		return
	}
	defer syscall.CloseHandle(syscall.Handle(mutex))
	if err == syscall.ERROR_ALREADY_EXISTS {
		// The first process may still be creating its window.
		for range 20 {
			window, _, _ := user.NewProc("FindWindowW").Call(uintptr(unsafe.Pointer(wide(windowName))), 0)
			if window != 0 {
				user.NewProc("ShowWindowAsync").Call(window, 9) // SW_RESTORE
				user.NewProc("SetForegroundWindow").Call(window)
				if launch {
					user.NewProc("PostMessageW").Call(window, wmLaunch, 0, 0)
				}
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
		showMessage(0, tr("PawPeek 已在运行，请稍后重试。"))
		return
	}

	home := os.Getenv("CODEX_HOME")
	if home == "" {
		dir, err := os.UserHomeDir()
		if err != nil {
			showMessage(0, tr("无法定位用户目录。"))
			return
		}
		home = filepath.Join(dir, ".codex")
	}
	if err := runInstaller(home, launch); err != nil {
		showMessage(0, err.Error())
	}
}

func wide(s string) *uint16 {
	p, _ := syscall.UTF16PtrFromString(s)
	return p
}

// Ask Windows for this user's registered packages, including those installed on other drives.
func packageApps(family string) []string {
	list := kernel.NewProc("GetPackagesByPackageFamily")
	path := kernel.NewProc("GetPackagePathByFullName")
	if list.Find() != nil || path.Find() != nil {
		return nil
	}
	id, _ := syscall.UTF16PtrFromString(family)
	var count, length uint32
	code, _, _ := list.Call(uintptr(unsafe.Pointer(id)), uintptr(unsafe.Pointer(&count)), 0, uintptr(unsafe.Pointer(&length)), 0)
	if code != uintptr(syscall.ERROR_INSUFFICIENT_BUFFER) || count == 0 || length == 0 {
		return nil
	}
	names := make([]*uint16, count)
	buf := make([]uint16, length)
	code, _, _ = list.Call(uintptr(unsafe.Pointer(id)), uintptr(unsafe.Pointer(&count)), uintptr(unsafe.Pointer(&names[0])),
		uintptr(unsafe.Pointer(&length)), uintptr(unsafe.Pointer(&buf[0])))
	if code != 0 {
		return nil
	}
	var dirs []string
	var dir [32768]uint16
	for _, name := range names[:count] {
		size := uint32(len(dir))
		code, _, _ = path.Call(uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(&size)), uintptr(unsafe.Pointer(&dir[0])))
		if code == 0 {
			dirs = append(dirs, filepath.Join(syscall.UTF16ToString(dir[:size]), "app"))
		}
	}
	return dirs
}

func installRoots() []string {
	var roots []string
	// CSIDL_PROGRAM_FILES, CSIDL_PROGRAM_FILESX86, CSIDL_LOCAL_APPDATA.
	for _, id := range []uintptr{0x26, 0x2a, 0x1c} {
		var dir [260]uint16
		code, _, _ := shell.NewProc("SHGetFolderPathW").Call(0, id, 0, 0, uintptr(unsafe.Pointer(&dir[0])))
		if code == 0 {
			root := syscall.UTF16ToString(dir[:])
			if id == 0x1c {
				root = filepath.Join(root, "Programs")
			}
			roots = append(roots, root)
		}
	}
	return roots
}

func findClient(selected string) string {
	dirs := packageApps(codexFamily)
	if alias := desktopAlias(dirs, selected); alias != "" {
		return alias
	}
	for _, root := range installRoots() {
		if selected != "" {
			// A custom install must still be an Electron app under a known program root.
			if rel, err := filepath.Rel(root, selected); err == nil && filepath.IsLocal(rel) {
				dir := filepath.Dir(selected)
				if info, err := os.Stat(filepath.Join(dir, "resources", "app.asar")); err == nil && info.Mode().IsRegular() {
					dirs = append(dirs, dir)
				}
			}
		}
		for _, sub := range []string{"Codex", `OpenAI\Codex`, "ChatGPT", `OpenAI\ChatGPT`} {
			dirs = append(dirs, filepath.Join(root, sub))
		}
	}
	dirs = append(dirs, packageApps("OpenAI.ChatGPT-Desktop_2p2nqsd0c76g0")...)
	for _, dir := range dirs {
		if !fixedDrive(dir) {
			continue
		}
		for _, name := range []string{"Codex.exe", "ChatGPT.exe"} {
			path := filepath.Join(dir, name)
			if selected != "" && !strings.EqualFold(selected, path) {
				continue
			}
			if localExecutable(path) {
				return path
			}
		}
	}
	return ""
}

func fixedDrive(path string) bool {
	drive := filepath.VolumeName(path)
	if len(drive) != 2 || !filepath.IsAbs(path) {
		return false
	}
	kind, _, _ := kernel.NewProc("GetDriveTypeW").Call(uintptr(unsafe.Pointer(wide(drive + `\`))))
	return kind == 3 // DRIVE_FIXED
}

// Opening the file directly avoids listing the protected WindowsApps directory.
// Check its final path to reject symbolic links and directory junctions.
func localExecutable(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	if info, err := f.Stat(); err != nil || !info.Mode().IsRegular() {
		return false
	}
	return strings.EqualFold(handlePath(f), path)
}

func desktopAlias(dirs []string, selected string) string {
	if len(dirs) == 0 {
		return ""
	}
	var local [260]uint16
	// CSIDL_LOCAL_APPDATA. Never look up a desktop alias through PATH.
	hr, _, _ := shell.NewProc("SHGetFolderPathW").Call(0, 0x1c, 0, 0, uintptr(unsafe.Pointer(&local[0])))
	root := filepath.Join(syscall.UTF16ToString(local[:]), "Microsoft", "WindowsApps")
	if hr != 0 || !fixedDrive(root) {
		return ""
	}
	for _, base := range []string{filepath.Join(root, codexFamily), root} {
		path := filepath.Join(base, "chatgpt-desktop.exe")
		target := aliasTarget(path)
		if target == "" {
			continue
		}
		for _, dir := range dirs {
			// A shortcut made by an older build may name the other EXE in the same package.
			chatgpt := filepath.Join(dir, "ChatGPT.exe")
			codex := filepath.Join(dir, "Codex.exe")
			if !fixedDrive(dir) || (!strings.EqualFold(target, chatgpt) && !strings.EqualFold(target, codex)) {
				continue
			}
			if selected == "" || strings.EqualFold(selected, path) ||
				strings.EqualFold(selected, chatgpt) || strings.EqualFold(selected, codex) {
				return path
			}
		}
	}
	return ""
}

// An ordinary file with the same name, or another app's global alias, must
// never receive the private pipe handles.
func aliasTarget(path string) string {
	h, err := syscall.CreateFile(wide(path), 0, syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE|syscall.FILE_SHARE_DELETE,
		nil, syscall.OPEN_EXISTING, syscall.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return ""
	}
	defer syscall.CloseHandle(h)
	// IO_REPARSE_TAG_APPEXECLINK: header, version, then UTF-16 strings.
	var buf struct {
		tag            uint32
		size, reserved uint16
		version        uint32
		data           [(syscall.MAXIMUM_REPARSE_DATA_BUFFER_SIZE - 12) / 2]uint16
	}
	var n uint32
	err = syscall.DeviceIoControl(h, syscall.FSCTL_GET_REPARSE_POINT, nil, 0, (*byte)(unsafe.Pointer(&buf)),
		uint32(unsafe.Sizeof(buf)), &n, nil)
	if err != nil || buf.tag != 0x8000001b || n < 12 || n > uint32(unsafe.Sizeof(buf)) || n%2 != 0 || n != uint32(buf.size)+8 {
		return ""
	}
	fields := strings.SplitN(string(utf16.Decode(buf.data[:(n-12)/2])), "\x00", 4)
	if len(fields) != 4 || !strings.EqualFold(fields[0], codexFamily) {
		return ""
	}
	family, id, _ := strings.Cut(fields[1], "!")
	if !strings.EqualFold(family, codexFamily) || id == "" {
		return ""
	}
	return sessionPath(fields[2])
}
