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

type desktopApp struct {
	kind, name, publisher string
}

// Keep this order stable for DesktopClientMask and the legacy DesktopClient index.
// Each shortcut stores its own executable selection.
var desktopApps = [...]desktopApp{
	{"codex", "Codex", ""},
	{"deepseek", "DeepSeek Harness", "Hangzhou DeepSeek Artificial Intelligence Co., Ltd."},
	{"antigravity", "Antigravity", "Google LLC"},
}

func desktopText(kind, key string) string {
	text := tr(key)
	for _, app := range desktopApps {
		if app.kind == kind {
			return strings.ReplaceAll(text, "Codex", app.name)
		}
	}
	return text
}

// A normal shortcut has one flag and an optional path. A verified update can
// restore several clients with one flag each. Paths are read from owned links.
func launchClients(args []string) []int {
	var launches []int
	var seen [len(desktopApps)]bool
	for _, arg := range args {
		matched := false
		for i, app := range desktopApps {
			if arg == app.launchArg() {
				if !seen[i] {
					launches = append(launches, i)
					seen[i] = true
				}
				matched = true
				break
			}
		}
		if !matched {
			break
		}
	}
	return launches
}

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
			!strings.Contains(pulseScript, "function deepSeekHarness(") ||
			!strings.Contains(pulseScript, "function antigravity(") ||
			!strings.Contains(pulseScript, "class PulseHistory") ||
			!strings.Contains(pulseScript, "function liveActorMask(") ||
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
	launches := launchClients(os.Args[1:])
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
				for _, launch := range launches {
					// Older installers treat every wmLaunch as a request to open Codex.
					message := uintptr(wmLaunch)
					if launch != 0 {
						message = wmLaunchOther
					}
					user.NewProc("PostMessageW").Call(window, message, uintptr(launch), 0)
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
	if err := runInstaller(home, launches); err != nil {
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

func desktopKind(executable string) string {
	if executable == "" {
		return ""
	}
	for _, app := range desktopApps {
		if strings.EqualFold(executable, app.findClient(executable)) {
			return app.kind
		}
	}
	return ""
}

func (app desktopApp) findClient(selected string) string {
	if app.kind != "codex" {
		name := app.name + ".exe"
		if selected != "" && !strings.EqualFold(filepath.Base(selected), name) {
			return ""
		}
		for _, root := range installRoots() {
			path := filepath.Join(root, app.name, name)
			if selected != "" {
				if rel, err := filepath.Rel(root, selected); err != nil || !filepath.IsLocal(rel) {
					continue
				}
				path = filepath.Join(filepath.Dir(selected), name)
				if !strings.EqualFold(selected, path) {
					continue
				}
			}
			if fixedDrive(path) && localExecutable(path) &&
				localExecutable(filepath.Join(filepath.Dir(path), "resources", "app.asar")) && app.matchesDesktop(path) {
				return path
			}
		}
		return ""
	}
	if selected != "" {
		switch strings.ToLower(filepath.Base(selected)) {
		case "codex.exe", "chatgpt.exe", "chatgpt-desktop.exe":
		default:
			return ""
		}
	}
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

func systemDirectory() string {
	var dir [260]uint16
	n, _, _ := kernel.NewProc("GetSystemDirectoryW").Call(uintptr(unsafe.Pointer(&dir[0])), uintptr(len(dir)))
	if n == 0 || n >= uintptr(len(dir)) {
		return ""
	}
	return syscall.UTF16ToString(dir[:n])
}

// Both desktop apps install into user-writable locations. Check the publisher
// from the verified signature and the signed product name before sharing pipes.
func (app desktopApp) matchesDesktop(path string) bool {
	system := systemDirectory()
	if system == "" || app.publisher == "" {
		return false
	}
	trust := syscall.NewLazyDLL(filepath.Join(system, "wintrust.dll"))
	verify := trust.NewProc("WinVerifyTrust")
	provider := trust.NewProc("WTHelperProvDataFromStateData")
	signer := trust.NewProc("WTHelperGetProvSignerFromChain")
	certificate := trust.NewProc("WTHelperGetProvCertFromChain")
	if verify.Find() != nil || provider.Find() != nil || signer.Find() != nil || certificate.Find() != nil {
		return false
	}
	// WINTRUST_ACTION_GENERIC_VERIFY_V2, WINTRUST_FILE_INFO and WINTRUST_DATA.
	action := syscall.GUID{Data1: 0xaac56b, Data2: 0xcd44, Data3: 0x11d0, Data4: [8]byte{0x8c, 0xc2, 0, 0xc0, 0x4f, 0xc2, 0x95, 0xee}}
	var file struct {
		size            uint32
		path            *uint16
		handle, subject uintptr
	}
	file.size, file.path = uint32(unsafe.Sizeof(file)), wide(path)
	var data struct {
		size                   uint32
		callback, client       uintptr
		ui, revocation, choice uint32
		file                   unsafe.Pointer
		action                 uint32
		state, url             uintptr
		flags, context         uint32
		settings               uintptr
	}
	data.size, data.file = uint32(unsafe.Sizeof(data)), unsafe.Pointer(&file)
	data.ui, data.choice, data.action, data.flags = 2, 1, 1, 0x1000 // No UI, file, verify, cached certificates only.
	result, _, _ := verify.Call(^uintptr(0), uintptr(unsafe.Pointer(&action)), uintptr(unsafe.Pointer(&data)))
	defer func() {
		data.action = 2 // WTD_STATEACTION_CLOSE
		verify.Call(^uintptr(0), uintptr(unsafe.Pointer(&action)), uintptr(unsafe.Pointer(&data)))
	}()
	if result != 0 || data.state == 0 {
		return false
	}
	chain, _, _ := provider.Call(data.state)
	if chain == 0 {
		return false
	}
	leaf, _, _ := signer.Call(chain, 0, 0, 0)
	if leaf == 0 {
		return false
	}
	entry, _, _ := certificate.Call(leaf, 0)
	if entry == 0 {
		return false
	}
	var cert struct { // CRYPT_PROVIDER_CERT prefix
		size    uint32
		context uintptr
	}
	kernel.NewProc("RtlMoveMemory").Call(uintptr(unsafe.Pointer(&cert)), entry, unsafe.Sizeof(cert))
	if cert.context == 0 {
		return false
	}
	var publisher [256]uint16
	crypt := syscall.NewLazyDLL(filepath.Join(system, "crypt32.dll"))
	n, _, _ := crypt.NewProc("CertGetNameStringW").Call(cert.context, 4, 0, 0,
		uintptr(unsafe.Pointer(&publisher[0])), uintptr(len(publisher))) // CERT_NAME_SIMPLE_DISPLAY_TYPE
	if n <= 1 || syscall.UTF16ToString(publisher[:]) != app.publisher {
		return false
	}

	version := syscall.NewLazyDLL(filepath.Join(system, "version.dll"))
	size, _, _ := version.NewProc("GetFileVersionInfoSizeW").Call(uintptr(unsafe.Pointer(file.path)), 0)
	if size == 0 || size > 1<<20 {
		return false
	}
	block := make([]byte, size)
	if ok, _, _ := version.NewProc("GetFileVersionInfoW").Call(uintptr(unsafe.Pointer(file.path)), 0, size,
		uintptr(unsafe.Pointer(&block[0]))); ok == 0 {
		return false
	}
	query := version.NewProc("VerQueryValueW")
	var translation *[2]uint16
	var length uint32
	if ok, _, _ := query.Call(uintptr(unsafe.Pointer(&block[0])), uintptr(unsafe.Pointer(wide(`\VarFileInfo\Translation`))),
		uintptr(unsafe.Pointer(&translation)), uintptr(unsafe.Pointer(&length))); ok == 0 || translation == nil || length < 4 {
		return false
	}
	key := fmt.Sprintf(`\StringFileInfo\%04x%04x\ProductName`, translation[0], translation[1])
	var product *uint16
	ok, _, _ := query.Call(uintptr(unsafe.Pointer(&block[0])), uintptr(unsafe.Pointer(wide(key))),
		uintptr(unsafe.Pointer(&product)), uintptr(unsafe.Pointer(&length)))
	return ok != 0 && product != nil && length <= 256 && syscall.UTF16ToString(unsafe.Slice(product, length)) == app.name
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
