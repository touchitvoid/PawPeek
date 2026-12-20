package main

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"unsafe"
)

const trayTitle = "趴趴喵 · PawPeek"

var (
	trayKernel = syscall.NewLazyDLL("kernel32.dll")
	trayShell  = syscall.NewLazyDLL("shell32.dll")
	trayUser   = syscall.NewLazyDLL("user32.dll")
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--self-check" {
		if appName == "" || !stableVersion.MatchString(version) ||
			!strings.Contains(pulseScript, "function installPulse(") ||
			!strings.Contains(pulseScript, "function renderPulse(") ||
			!strings.Contains(pulseScript, "data:image/webp;base64,UklGR") ||
			!sqliteAvailable() {
			fmt.Fprintln(os.Stderr, "PawPeek 自检失败，请检查版本、内嵌组件和系统 SQLite。")
			os.Exit(1)
		}
		return
	}

	runtime.LockOSThread()
	name, _ := syscall.UTF16PtrFromString(`Local\io.github.touchitvoid.PawPeek`)
	mutex, _, err := trayKernel.NewProc("CreateMutexW").Call(0, 0, uintptr(unsafe.Pointer(name)))
	if mutex == 0 {
		showMessage(0, "无法创建单实例锁。")
		return
	}
	defer syscall.CloseHandle(syscall.Handle(mutex))
	if err == syscall.ERROR_ALREADY_EXISTS {
		showMessage(0, "趴趴喵已在运行，请在通知区域点击猫爪。")
		return
	}

	home := os.Getenv("CODEX_HOME")
	if home == "" {
		dir, err := os.UserHomeDir()
		if err != nil {
			showMessage(0, "无法定位用户目录。")
			return
		}
		home = filepath.Join(dir, ".codex")
	}
	if err := runTray(home); err != nil {
		showMessage(0, err.Error())
	}
}

// Ask Windows for this user's registered packages, including those installed on other drives.
func packageApps(family string) []string {
	list := trayKernel.NewProc("GetPackagesByPackageFamily")
	path := trayKernel.NewProc("GetPackagePathByFullName")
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
		code, _, _ := trayShell.NewProc("SHGetFolderPathW").Call(0, id, 0, 0, uintptr(unsafe.Pointer(&dir[0])))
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
	dirs := packageApps("OpenAI.Codex_2p2nqsd0c76g0")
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
		drive := filepath.VolumeName(dir)
		if len(drive) != 2 || !filepath.IsAbs(dir) {
			continue
		}
		root, _ := syscall.UTF16PtrFromString(drive + `\`)
		if kind, _, _ := trayKernel.NewProc("GetDriveTypeW").Call(uintptr(unsafe.Pointer(root))); kind != 3 { // DRIVE_FIXED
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
