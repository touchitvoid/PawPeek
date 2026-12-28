package main

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"math/bits"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/image/draw"
	"golang.org/x/image/webp"
	bundle "pawpeek"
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

func commonDialog(window uintptr) *syscall.LazyDLL {
	system := systemDirectory()
	if system == "" {
		showMessage(window, tr("无法定位系统选择器。"))
		return nil
	}
	return syscall.NewLazyDLL(filepath.Join(system, "comdlg32.dll"))
}

func chooseClient(window uintptr, app desktopApp) string {
	dialog := commonDialog(window)
	if dialog == nil {
		return ""
	}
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
	names, caption := app.name+".exe", tr("选择客户端…")+" · "+app.name
	if app.kind == "codex" {
		names, caption = "Codex.exe;ChatGPT.exe", tr("选择 Codex 或 ChatGPT 桌面客户端")
	}
	filter := utf16.Encode([]rune(names + "\x00" + names + "\x00\x00"))
	title, _ := syscall.UTF16PtrFromString(caption)
	settings := openFileName{owner: window, filter: &filter[0], file: &path[0], maxFile: uint32(len(path)), title: title,
		flags: 0x0208180c} // Explorer, existing file and path, no recent item or current-directory change.
	settings.size = uint32(unsafe.Sizeof(settings))
	if ok, _, _ := dialog.NewProc("GetOpenFileNameW").Call(uintptr(unsafe.Pointer(&settings))); ok != 0 {
		return syscall.UTF16ToString(path[:])
	}
	if code, _, _ := dialog.NewProc("CommDlgExtendedError").Call(); code != 0 {
		showMessage(window, tr("无法打开文件选择器。"))
	}
	return ""
}

const (
	wmLaunch       = 0x8001
	wmDispatch     = 0x8002
	wmLaunchOther  = 0x8003
	chooseID       = 102
	updateID       = 103
	systemID       = 104
	lightID        = 105
	darkID         = 106
	hoverID        = 107
	clickID        = 108
	classicID      = 109
	globalID       = 110
	chinaID        = 111
	allID          = 112
	doujieID       = 113
	seedID         = 114
	pickerID       = 115
	doneID         = 116
	barID          = 117
	fieldsID       = 118
	resetID        = 119
	fieldID        = 120 // consecutive IDs in display order
	resetEffectsID = 160
	effectID       = 161 // companionNames followed by the separate Seed animation
	liveActorsID   = 173
	droolActorsID  = 174
	scaleID        = 180
	resetScaleID   = 181
	languageID     = 182
	liveToggleID   = 183
	desktopID      = 184 // one consecutive range per row control, in desktopApps order
	desktopCheckID = 187
	actionID       = 190
	uninstallID    = 193
	settingsKey    = `Software\PawPeek`
	darkBackground = 0x24201e
	updateTimer    = 1
	exitTimer      = 2
)

const (
	minCompanionScale  = 75
	maxCompanionScale  = 125
	companionScaleStep = 5
)

var companionGroups = [...]struct{ key, title string }{
	{"classic", "经典组 · 5 人"}, {"global", "海外组 · 4 人"},
	{"china", "国模组 · 7 人"}, {"all", "全员 · 11 人"},
}

// Both Doubao styles share a face bit. Only Live2D has an extra bit for Seed.
var companionNames = [...]string{
	"Gemini", "GPT", "Claude", "Grok", "GLM", "DeepSeek", "Kimi", "Qwen", "豆包", "MiniMax", "MiMo",
}

var companionOrder = map[string][]int{
	"classic": {0, 5, 1, 2, 3},
	"global":  {0, 1, 2, 3},
	"china":   {4, 5, 6, 7, 8, 9, 10},
}

// Each pipe owns its runtime state. The management window only selects which
// connection to edit. Its selection is never read by a pipe goroutine.
type desktopConnection struct {
	desktop                       desktopApp
	check, status, action, remove uintptr
	checked                       bool
	client, selected, message     string
	installed, running            bool
	mounted                       int
	enabled, closeRequested       atomic.Bool
	visibleBar                    atomic.Pointer[barSnapshot]
	settingsChanged               chan struct{}
}

type installer struct {
	window, path, status, hint, choose, update    uintptr
	layoutUpdate                                  func(bool)
	picker, barToggle, fieldsButton, fieldSummary uintptr
	scalePicker, languagePicker, subtitle         uintptr
	labels                                        map[uintptr]string
	groupButtons                                  [len(companionGroups)]uintptr
	effectButtons                                 [len(companionNames) + 1]uintptr
	resetEffects                                  uintptr
	editingDrool                                  bool
	mainControls, pickerControls, fieldControls   []uintptr
	picking                                       uintptr
	bar                                           dataBar
	fieldRows                                     [len(defaultFields)]uintptr
	styleButtons                                  [len(defaultFields)]uintptr
	editor                                        styleEditor
	fieldBounds                                   [len(defaultFields)]image.Rectangle
	drag                                          *fieldDrag
	pickerIcon                                    *image.RGBA
	previewSize                                   image.Point
	previews, droolPreviews                       map[string]*image.RGBA
	home, programs                                string
	clients                                       [len(desktopApps)]desktopConnection
	current                                       *desktopConnection
	theme                                         uint32
	companionGroup, doubaoStyle, droolMask        uint32
	darkBrush                                     uintptr
	appearance                                    atomic.Value // resolved "light" or "dark" for the pipe
	companions                                    atomic.Value // resolved artwork key for the pipe
	companionScale                                atomic.Uint32
	live2D                                        atomic.Bool
	liveDisabledMask                              atomic.Uint32
	popupTrigger                                  atomic.Uint32
	dispatch                                      chan func()
	updates                                       atomic.Pointer[updateStatus]
	checking, manualUpdate                        bool
	pending                                       *downloadedUpdate
	afterExit, applying                           bool
	permit                                        io.WriteCloser
	reconnect                                     []desktopApp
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

func writeSetting(name string, value uint32) bool {
	code, _, _ := shSetValue.Call(syscall.HKEY_CURRENT_USER,
		uintptr(unsafe.Pointer(wide(settingsKey))), uintptr(unsafe.Pointer(wide(name))),
		syscall.REG_DWORD, uintptr(unsafe.Pointer(&value)), unsafe.Sizeof(value))
	return code == 0
}

func (t *installer) applyTheme() {
	appearance := "light"
	var dark int32
	if t.theme == darkID-systemID || (t.theme == 0 && readSetting(
		`Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, "AppsUseLightTheme", 1) == 0) {
		appearance, dark = "dark", 1
	}
	changed := t.appearance.Load() != appearance
	if changed {
		t.appearance.Store(appearance)
		if dwmSetAttribute.Find() == nil {
			// DWMWA_USE_IMMERSIVE_DARK_MODE used attribute 19 on older Windows 10.
			if hr, _, _ := dwmSetAttribute.Call(t.window, 20, uintptr(unsafe.Pointer(&dark)), unsafe.Sizeof(dark)); int32(hr) < 0 {
				dwmSetAttribute.Call(t.window, 19, uintptr(unsafe.Pointer(&dark)), unsafe.Sizeof(dark))
			}
		}
	}
	t.refreshSettings(changed)
}

func (t *installer) companionKey(group uint32) string {
	art := companionGroups[group].key
	if group >= chinaID-classicID && t.doubaoStyle == seedID-doujieID {
		art += "Seed"
	}
	return art
}

func (t *installer) applyCompanions() {
	art := t.companionKey(t.companionGroup)
	if t.droolMask != 0 {
		art += ":" + strconv.FormatUint(uint64(t.droolMask), 10)
	}
	changed := t.companions.Load() != art
	t.companions.Store(art)
	title := tr(companionGroups[t.companionGroup].title)
	if t.companionGroup >= chinaID-classicID {
		title += " · " + tr([...]string{"豆姐", "Seed 娘"}[t.doubaoStyle])
	}
	setText(t.picker, title+"    "+tr("预览与选择…"))
	for i, group := range companionGroups {
		mark := "○  "
		if uint32(i) == t.companionGroup {
			mark = "●  "
		}
		setText(t.groupButtons[i], mark+tr(group.title))
	}
	t.updateEffectButtons()
	t.refreshSettings(changed)
}

func (t *installer) effectSelected(bit int) bool {
	if t.editingDrool {
		return t.droolMask&(1<<bit) != 0
	}
	return t.liveDisabledMask.Load()&(1<<bit) == 0
}

func (t *installer) updateEffectButtons() {
	var enabled uintptr = 1
	if t.editingDrool {
		setText(t.resetEffects, tr("恢复原画"))
	} else {
		setText(t.resetEffects, tr("全选"))
		if !t.live2D.Load() {
			enabled = 0
		}
	}
	enable := user.NewProc("EnableWindow")
	enable.Call(t.resetEffects, enabled)
	for i, handle := range t.effectButtons {
		name := "Seed 娘"
		if i < len(companionNames) {
			name = companionNames[i]
			if !t.editingDrool && name == "豆包" {
				name = "豆姐"
			}
		} else if t.picking == pickerID {
			var visible uintptr = 5 // SW_SHOW
			if t.editingDrool {
				visible = 0
			}
			user.NewProc("ShowWindow").Call(handle, visible)
		}
		label := tr(name)
		if t.effectSelected(i) {
			label = "√ " + label
		}
		setText(handle, label)
		enable.Call(handle, enabled)
	}
}

func (t *installer) setLiveDisabledMask(mask uint32) {
	if !t.live2D.Load() || t.liveDisabledMask.Swap(mask) == mask {
		return
	}
	t.updateEffectButtons()
	t.refreshSettings(true)
	if !writeSetting("LiveDisabledMask", mask) {
		showMessage(t.window, tr("无法保存 Live2D 设置，仅本次生效。"))
	}
}

func companionIcon(side int) (*image.RGBA, error) {
	img, err := png.Decode(bytes.NewReader(bundle.DeepSeekIcon))
	if err != nil {
		return nil, err
	}
	icon := image.NewRGBA(image.Rect(0, 0, side, side))
	draw.CatmullRom.Scale(icon, icon.Bounds(), img, img.Bounds(), draw.Src, nil)
	return icon, nil
}

func companionPreviews(size image.Point, art map[string][]byte) (map[string]*image.RGBA, error) {
	sources := make(map[string]image.Image)
	for name, data := range art {
		img, err := webp.Decode(bytes.NewReader(data))
		if err != nil {
			return nil, err
		}
		sources[name] = img
	}
	for _, suffix := range []string{"", "Seed"} {
		left, right := sources["global"], sources["china"+suffix]
		offset := image.Pt(left.Bounds().Dx(), 0)
		joined := image.NewRGBA(right.Bounds().Add(offset).Union(left.Bounds()))
		draw.Draw(joined, left.Bounds(), left, image.Point{}, draw.Src)
		draw.Draw(joined, right.Bounds().Add(offset), right, image.Point{}, draw.Src)
		sources["all"+suffix] = joined
	}
	previews := make(map[string]*image.RGBA)
	for name, img := range sources {
		src := img.Bounds()
		if name == "classic" {
			src.Min.Y, src.Max.Y = 58, 298 // Strip the original artwork's transparent padding.
		}
		width := min(size.X, size.Y*src.Dx()/src.Dy())
		thumb := image.NewRGBA(image.Rect(0, 0, width, width*src.Dy()/src.Dx()))
		draw.CatmullRom.Scale(thumb, thumb.Bounds(), img, src, draw.Src, nil)
		previews[name] = thumb
	}
	return previews, nil
}

func (t *installer) companionPreview(group uint32) *image.RGBA {
	key := t.companionKey(group)
	base := t.previews[key]
	if base == nil || t.droolMask == 0 {
		return base
	}
	// The all-companions thumbnail joins both groups before scaling.
	parts := []string{key}
	if group == allID-classicID {
		parts = []string{"global", t.companionKey(chinaID - classicID)}
	}
	width := 0
	for _, name := range parts {
		cuts := bundle.DroolCuts[name]
		width += cuts[len(cuts)-1]
	}
	frame := image.NewRGBA(base.Bounds())
	draw.Draw(frame, frame.Bounds(), base, image.Point{}, draw.Src)
	offset := 0
	for _, name := range parts {
		cuts := bundle.DroolCuts[name]
		if name == "chinaSeed" {
			name = "china"
		}
		x := func(i int) int { return ((offset+cuts[i])*frame.Bounds().Dx() + width/2) / width }
		for i, bit := range companionOrder[name] {
			if t.droolMask&(1<<bit) != 0 {
				rect := image.Rect(x(i), 0, x(i+1), frame.Bounds().Dy())
				draw.Draw(frame, rect, t.droolPreviews[key], rect.Min, draw.Over)
			}
		}
		offset += cuts[len(cuts)-1]
	}
	return frame
}

func (t *installer) setDroolMask(mask uint32) {
	if mask == t.droolMask {
		return
	}
	t.droolMask = mask
	t.applyCompanions()
	if !writeSetting("DroolMask", mask) {
		showMessage(t.window, tr("无法保存流口水设置，仅本次生效。"))
	}
}

func (t *installer) showPicker(id uintptr) {
	if t.picking == id {
		return
	}
	if id == pickerID && t.previews == nil {
		var err error
		t.droolPreviews, err = companionPreviews(t.previewSize, bundle.DroolArt)
		if err == nil {
			t.previews, err = companionPreviews(t.previewSize, bundle.CompanionArt)
		}
		if err != nil {
			showMessage(t.window, tr("无法读取 AI 娘预览图，请重新安装 PawPeek。"))
			return
		}
	}
	if t.drag != nil {
		user.NewProc("ReleaseCapture").Call()
	}
	pages := map[uintptr][]uintptr{0: t.mainControls, pickerID: t.pickerControls, fieldsID: t.fieldControls, styleID: t.editor.controls}
	previous := t.picking
	t.picking = id
	visibility := user.NewProc("ShowWindow")
	for _, handle := range pages[previous] {
		visibility.Call(handle, 0)
	}
	for _, handle := range pages[id] {
		if handle != t.choose {
			visibility.Call(handle, 5)
		}
	}
	focus := t.picker
	switch id {
	case 0:
		if previous == fieldsID || previous == styleID {
			focus = t.fieldsButton
		}
		t.render()
	case pickerID:
		t.updateEffectButtons()
		focus = t.groupButtons[t.companionGroup]
	case fieldsID:
		for i, field := range t.bar.Fields {
			if t.current.desktop.supports(field.Key) {
				focus = t.fieldRows[i]
				break
			}
		}
		if previous == styleID {
			focus = t.styleButtons[t.editor.row]
		}
	case styleID:
		t.loadStyle()
		focus = t.editor.text
	}
	user.NewProc("SetFocus").Call(focus)
	t.refreshSettings(false)
}

func (c *desktopConnection) refresh() {
	if c.running {
		select {
		case c.settingsChanged <- struct{}{}:
		default:
		}
	}
}

func (t *installer) refreshSettings(changed bool) {
	if changed {
		for i := range t.clients {
			t.clients[i].refresh()
		}
	}
	user.NewProc("RedrawWindow").Call(t.window, 0, 0, 0x85) // invalidate and erase all children
}

func readDesktopClients() uint32 {
	// Fall back to the legacy selection only when the mask is absent.
	// Zero is a valid mask with all clients turned off.
	index := readSetting(settingsKey, "DesktopClient", 0)
	if index >= uint32(len(desktopApps)) {
		index = 0
	}
	return readSetting(settingsKey, "DesktopClientMask", 1<<index) & ((1 << len(desktopApps)) - 1)
}

func runInstaller(home string, launches []int) error {
	user.NewProc("SetProcessDPIAware").Call()
	hr, _, _ := ole.NewProc("CoInitializeEx").Call(0, 2) // COINIT_APARTMENTTHREADED
	if int32(hr) < 0 {
		return errors.New(tr("无法初始化 Windows 桌面组件。"))
	}
	defer ole.NewProc("CoUninitialize").Call()

	programs, err := programsPath()
	if err != nil {
		return err
	}
	t := &installer{home: home, programs: programs, labels: make(map[uintptr]string), dispatch: make(chan func(), 8)}
	checked := readDesktopClients()
	for i, app := range desktopApps {
		c := &t.clients[i]
		c.desktop = app
		c.checked = checked&(1<<i) != 0
		c.settingsChanged = make(chan struct{}, 1)
		if c.checked && t.current == nil {
			t.current = c
		}
	}
	if t.current == nil {
		t.current = &t.clients[0]
	}
	t.theme = readSetting(settingsKey, "Theme", 0)
	if t.theme > darkID-systemID {
		t.theme = 0
	}
	if readSetting(settingsKey, "PopupTrigger", 0) == clickID-hoverID {
		t.popupTrigger.Store(clickID - hoverID)
	}
	if group := readSetting(settingsKey, "CompanionGroup", 0); group <= allID-classicID {
		t.companionGroup = group
	}
	if style := readSetting(settingsKey, "DoubaoStyle", 0); style <= seedID-doujieID {
		t.doubaoStyle = style
	}
	t.droolMask = readSetting(settingsKey, "DroolMask", 0) & ((1 << len(companionNames)) - 1)
	t.live2D.Store(readSetting(settingsKey, "Live2D", 1) != 0)
	t.liveDisabledMask.Store(readSetting(settingsKey, "LiveDisabledMask", 0) & ((1 << len(t.effectButtons)) - 1))
	percent := readSetting(settingsKey, "CompanionScale", 100)
	if percent < minCompanionScale || percent > maxCompanionScale || (percent-minCompanionScale)%companionScaleStep != 0 {
		percent = 100
	}
	t.companionScale.Store(percent)
	t.bar = readDataBar()
	t.darkBrush, _, _ = gdi.NewProc("CreateSolidBrush").Call(darkBackground)
	if t.darkBrush == 0 {
		return errors.New(tr("无法创建窗口画刷。"))
	}
	defer gdi.NewProc("DeleteObject").Call(t.darkBrush)
	instance, _, _ := kernel.NewProc("GetModuleHandleW").Call(0)
	icon, _, _ := user.NewProc("LoadIconW").Call(instance, 1)
	cursor, _, _ := user.NewProc("LoadCursorW").Call(0, 32512)
	class := windowClass{proc: syscall.NewCallback(t.windowProc), instance: instance, name: wide(windowName), icon: icon, cursor: cursor, background: 6}
	if atom, _, _ := user.NewProc("RegisterClassW").Call(uintptr(unsafe.Pointer(&class))); atom == 0 {
		return errors.New(tr("无法注册安装窗口。"))
	}

	const style = 0x00ca0000 // caption, system menu, minimize
	const clientW, clientH = 484, 488
	var frame, area struct{ left, top, right, bottom int32 }
	user.NewProc("AdjustWindowRect").Call(uintptr(unsafe.Pointer(&frame)), style, 0)
	if ok, _, _ := user.NewProc("SystemParametersInfoW").Call(0x30, 0, uintptr(unsafe.Pointer(&area)), 0); ok == 0 { // SPI_GETWORKAREA
		w, _, _ := user.NewProc("GetSystemMetrics").Call(0)
		h, _, _ := user.NewProc("GetSystemMetrics").Call(1)
		area.right, area.bottom = int32(w), int32(h)
	}
	// Keep the action buttons above the taskbar on small high-DPI displays.
	dpi, _, _ := user.NewProc("GetDpiForSystem").Call()
	availableW := uintptr(area.right - area.left - (frame.right - frame.left))
	availableH := uintptr(area.bottom - area.top - (frame.bottom - frame.top))
	dpi = min(dpi, availableW*96/clientW, availableH*96/clientH)
	scale := func(n int) uintptr { return uintptr((n*int(dpi) + 48) / 96) }
	width, height := scale(clientW)+uintptr(frame.right-frame.left), scale(clientH)+uintptr(frame.bottom-frame.top)
	x, y := uintptr(area.left)+(availableW-scale(clientW))/2, uintptr(area.top)+(availableH-scale(clientH))/2
	create := user.NewProc("CreateWindowExW")
	t.window, _, _ = create.Call(0, uintptr(unsafe.Pointer(class.name)), uintptr(unsafe.Pointer(wide("PawPeek"))),
		style, x, y, width, height, 0, 0, instance, 0)
	if t.window == 0 {
		return errors.New(tr("无法创建安装窗口。"))
	}

	font := func(size int, weight uintptr) uintptr {
		h, _, _ := gdi.NewProc("CreateFontW").Call(-scale(size), 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, 5, 0,
			uintptr(unsafe.Pointer(wide("Microsoft YaHei UI"))))
		return h
	}
	title, body, bold, caption := font(24, 700), font(14, 400), font(15, 600), font(12, 400)
	for _, f := range []uintptr{title, body, bold, caption} {
		defer gdi.NewProc("DeleteObject").Call(f)
	}
	defer user.NewProc("DestroyWindow").Call(t.window)
	failed := false
	controls := &t.mainControls
	add := func(kind, label string, flags, id, face uintptr, x, y, w, h int) uintptr {
		if controls == &t.mainControls {
			flags |= 0x10000000 // WS_VISIBLE
		}
		handle, _, _ := create.Call(0, uintptr(unsafe.Pointer(wide(kind))), 0,
			0x40000000|flags, scale(x), scale(y), scale(w), scale(h), t.window, id, instance, 0)
		if handle == 0 {
			failed = true
		}
		user.NewProc("SendMessageW").Call(handle, 0x30, face, 0) // WM_SETFONT
		if label != "" {
			t.labels[handle] = label
		}
		*controls = append(*controls, handle)
		return handle
	}
	const button = 0x1000b // WS_TABSTOP | BS_OWNERDRAW
	logo := add("STATIC", "", 0x43, 0, body, 24, 20, 56, 56)
	bigIcon, _, _ := user.NewProc("LoadImageW").Call(instance, 1, 1, scale(56), scale(56), 0)
	defer user.NewProc("DestroyIcon").Call(bigIcon)
	user.NewProc("SendMessageW").Call(logo, 0x170, bigIcon, 0) // STM_SETICON
	add("STATIC", "PawPeek", 0, 0, title, 94, 18, 220, 34)
	t.subtitle = add("STATIC", "", 0, 0, body, 95, 53, 220, 22)
	t.update = add("BUTTON", "", button, updateID, body, 318, 32, 142, 32)
	t.layoutUpdate = func(downloading bool) {
		y, h, face := 32, 32, body
		if downloading {
			y, h, face = 18, 58, caption
		}
		user.NewProc("SendMessageW").Call(t.update, 0x30, face, 0) // WM_SETFONT
		user.NewProc("MoveWindow").Call(t.update, scale(318), scale(y), scale(142), scale(h), 1)
	}
	add("STATIC", "", 0x10, 0, body, 24, 84, 436, 2)
	for i := range t.clients {
		c := &t.clients[i]
		y := 91 + 34*i
		c.check = add("BUTTON", c.desktop.name, 0x10002, desktopCheckID+uintptr(i), body, 24, y, 158, 28) // WS_TABSTOP | BS_CHECKBOX
		c.status = add("BUTTON", "", button, desktopID+uintptr(i), caption, 188, y, 100, 28)
		c.action = add("BUTTON", "", button, actionID+uintptr(i), caption, 296, y, 78, 28)
		c.remove = add("BUTTON", "卸载", button, uninstallID+uintptr(i), caption, 382, y, 78, 28)
	}
	t.path = add("STATIC", "", 0x8080, 0, caption, 24, 194, 286, 20) // SS_PATHELLIPSIS | SS_NOPREFIX
	t.choose = add("BUTTON", "选择客户端…", button, chooseID, body, 318, 190, 142, 26)
	add("STATIC", "语言", 0, 0, bold, 24, 224, 112, 22)
	t.languagePicker = add("COMBOBOX", "", 0x210003, languageID, body, 140, 222, 320, 246)
	add("STATIC", "主题", 0, 0, bold, 24, 261, 112, 22)
	add("BUTTON", "跟随系统", button, systemID, body, 140, 255, 112, 32)
	add("BUTTON", "浅色", button, lightID, body, 260, 255, 96, 32)
	add("BUTTON", "深色", button, darkID, body, 364, 255, 96, 32)
	add("STATIC", "显示数据栏", 0, 0, bold, 24, 298, 112, 22)
	t.barToggle = add("BUTTON", "", button, barID, body, 140, 292, 156, 32)
	t.fieldsButton = add("BUTTON", "", button, fieldsID, body, 304, 292, 156, 32)
	add("STATIC", "数据弹窗", 0, 0, bold, 24, 335, 112, 22)
	add("BUTTON", "悬浮显示", button, hoverID, body, 140, 329, 156, 32)
	add("BUTTON", "点击显示", button, clickID, body, 304, 329, 156, 32)
	add("STATIC", "AI 娘选择", 0, 0, bold, 24, 372, 112, 22)
	t.picker = add("BUTTON", "", button, pickerID, body, 140, 366, 320, 32)
	t.pickerIcon, _ = companionIcon(int(scale(28)))
	t.status = add("STATIC", "", 0, 0, bold, 24, 406, 436, 23)
	t.hint = add("STATIC", "", 0, 0, body, 24, 432, 436, 52)

	controls = &t.pickerControls
	add("STATIC", "AI 娘选择", 0, 0, title, 24, 14, 204, 34)
	add("BUTTON", "Live2D", button, liveToggleID, body, 236, 16, 108, 32)
	done := add("BUTTON", "完成", button, doneID, body, 352, 16, 108, 32)
	add("STATIC", "AI 娘大小", 0, 0, bold, 24, 60, 112, 22)
	t.scalePicker = add("COMBOBOX", "", 0x210003, scaleID, body, 140, 58, 204, 246)
	send := user.NewProc("SendMessageW")
	for value := minCompanionScale; value <= maxCompanionScale; value += companionScaleStep {
		send.Call(t.scalePicker, 0x143, 0, uintptr(unsafe.Pointer(wide(strconv.Itoa(value)+"%")))) // CB_ADDSTRING
	}
	send.Call(t.scalePicker, 0x14e, uintptr((percent-minCompanionScale)/companionScaleStep), 0) // CB_SETCURSEL
	add("BUTTON", "恢复默认", button, resetScaleID, body, 352, 54, 108, 32)
	t.previewSize = image.Pt(int(scale(288)), int(scale(46)))
	for i := range companionGroups {
		t.groupButtons[i] = add("BUTTON", "", button, classicID+uintptr(i), body, 24, 92+56*i, 436, 50)
	}
	add("STATIC", "豆包形象", 0, 0, bold, 24, 324, 112, 22)
	add("BUTTON", "豆姐", button, doujieID, body, 140, 318, 156, 32)
	add("BUTTON", "Seed 娘", button, seedID, body, 304, 318, 156, 32)
	add("BUTTON", "角色动画", button, liveActorsID, caption, 24, 356, 120, 26)
	add("BUTTON", "流口水（可多选）", button, droolActorsID, caption, 152, 356, 192, 26)
	t.resetEffects = add("BUTTON", "", button, resetEffectsID, caption, 352, 356, 108, 26)
	for i := range t.effectButtons {
		t.effectButtons[i] = add("BUTTON", "", button, effectID+uintptr(i), body, 24+111*(i%4), 386+32*(i/4), 103, 28)
	}

	controls = &t.fieldControls
	t.fieldControls = append(t.fieldControls, done)
	add("STATIC", "数据栏字段", 0, 0, title, 24, 18, 196, 34)
	add("BUTTON", "重置勾选与排序", button, resetID, body, 224, 20, 120, 32)
	add("STATIC", "勾选要显示的字段，拖动调整顺序。最上方的字段显示在最左侧。", 0, 0, body, 24, 54, 436, 36)
	for i := range t.fieldRows {
		y := 90 + 36*i
		t.fieldRows[i] = add("BUTTON", "", button, fieldID+uintptr(i), body, 24, y, 346, 32)
		t.styleButtons[i] = add("BUTTON", "样式…", button, styleRowID+uintptr(i), body, 378, y, 82, 32)
		t.fieldBounds[i] = image.Rect(int(scale(24)), int(scale(y-2)), int(scale(24)+scale(346)), int(scale(y+34)))
	}
	t.fieldSummary = add("STATIC", "", 0, 0, body, 24, 454, 436, 24)

	controls = &t.editor.controls
	t.editor.controls = append(t.editor.controls, done)
	t.editor.addControls(add, title, bold, body, button)
	if failed {
		return errors.New(tr("无法创建安装控件。"))
	}
	for i := range t.clients {
		t.detect(&t.clients[i])
	}
	t.applyTheme()
	t.applyLanguage()
	t.render()
	if len(launches) == 0 {
		t.show()
	}
	for _, index := range launches {
		c := t.selectClient(index)
		if c.checked && c.installed {
			t.start(c)
		} else {
			t.show()
		}
	}
	if repository != "" {
		t.checkUpdates(false)
		user.NewProc("SetTimer").Call(t.window, updateTimer, uintptr(24*time.Hour/time.Millisecond), 0)
	}
	var msg windowMessage
	for {
		result, _, _ := user.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&msg)), 0, 0, 0)
		if int32(result) == -1 {
			return errors.New(tr("读取窗口消息失败。"))
		}
		if result == 0 {
			return nil
		}
		if t.picking == fieldsID && (msg.message == 0x201 || msg.message == 0x203) { // WM_LBUTTONDOWN / DBLCLK before button capture
			if row := slices.Index(t.fieldRows[:], msg.window); row >= 0 {
				user.NewProc("SetFocus").Call(msg.window)
				user.NewProc("SetCapture").Call(t.window)
				t.drag = &fieldDrag{from: row, to: row}
				t.refreshSettings(false)
				continue
			}
		}
		combo := msg.window == t.editor.icon || msg.window == t.editor.iconSize || msg.window == t.scalePicker || msg.window == t.languagePicker
		if msg.message == 0x100 && combo && (msg.wparam == 13 || msg.wparam == 27) {
			if open, _, _ := user.NewProc("SendMessageW").Call(msg.window, 0x157, 0, 0); open != 0 { // CB_GETDROPPEDSTATE
				user.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&msg)))
				continue
			}
		}
		if msg.message == 0x100 && msg.wparam == 13 { // Enter
			id, _, _ := user.NewProc("GetDlgCtrlID").Call(msg.window)
			if t.picking != 0 || msg.window == t.picker || msg.window == t.fieldsButton ||
				msg.window == t.barToggle || (id >= desktopID && id < uninstallID+uintptr(len(t.clients))) {
				target := msg.window
				if target == t.editor.text || target == t.editor.low || target == t.editor.high || combo {
					target = done
				}
				user.NewProc("SendMessageW").Call(target, 0xf5, 0, 0) // BM_CLICK
				continue
			}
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

func (t *installer) applyLanguage() {
	// Switching languages updates the existing controls without interrupting any pipe.
	for control, key := range t.labels {
		setText(control, tr(key))
	}
	setText(t.subtitle, tr("趴趴喵 · 用量栏")+"   v"+version)
	send := user.NewProc("SendMessageW")
	send.Call(t.languagePicker, 0x14b, 0, 0) // CB_RESETCONTENT
	current := languagePreference()
	for i, lang := range languageOptions {
		name := lang.name
		if lang.code == "system" {
			name = tr("跟随系统")
		}
		send.Call(t.languagePicker, 0x143, 0, uintptr(unsafe.Pointer(wide(name)))) // CB_ADDSTRING
		if lang.code == current {
			send.Call(t.languagePicker, 0x14e, uintptr(i), 0) // CB_SETCURSEL
		}
	}
	t.applyCompanions()
	t.applyDataBar(false)
	t.renderUpdate()
}

func (t *installer) detect(c *desktopConnection) {
	if c.running {
		return
	}
	selected, err := t.shortcut(c, false)
	if err == nil || c.installed {
		c.selected = selected
	}
	c.installed = err == nil
	c.client = c.desktop.findClient(c.selected)
	c.message = ""
	if err != nil && !os.IsNotExist(err) {
		c.message = err.Error()
	}
}

func (t *installer) selectClient(index int) *desktopConnection {
	c := &t.clients[index]
	if c != t.current {
		t.current = c
		t.applyDataBar(false)
	}
	t.render()
	return c
}

func (t *installer) toggleClient(c *desktopConnection) {
	c.checked = !c.checked
	if c.running {
		c.enabled.Store(c.checked && c.installed)
		c.refresh()
	}
	var mask uint32
	for i := range t.clients {
		if t.clients[i].checked {
			mask |= 1 << i
		}
	}
	t.render()
	if !writeSetting("DesktopClientMask", mask) {
		showMessage(t.window, tr("无法保存客户端设置，仅本次生效。"))
	}
}

func (t *installer) render() {
	if t.picking != 0 {
		return
	}
	enable, send := user.NewProc("EnableWindow"), user.NewProc("SendMessageW")
	for i := range t.clients {
		c := &t.clients[i]
		var checked, canAct, canRemove uintptr
		if c.checked {
			checked = 1
			if c.client != "" || c.running {
				canAct = 1
			}
		}
		state, action := "尚未安装", "安装"
		if c.installed {
			canRemove = 1
			state, action = "已安装", "打开"
			if c.running {
				switch {
				case !c.enabled.Load():
					state, action = "已隐藏", "显示"
				case c.mounted > 0:
					state, action = "已接入", "隐藏"
				default:
					state, action = "等待连接", "隐藏"
				}
			}
		}
		if !c.checked {
			state = "未启用"
		}
		send.Call(c.check, 0xf1, checked, 0) // BM_SETCHECK
		setText(c.status, tr(state))
		setText(c.action, tr(action))
		enable.Call(c.action, canAct)
		enable.Call(c.remove, canRemove)
	}
	c := t.current
	path := c.client
	if path == "" {
		path = tr("未找到客户端，请手动选择")
	}
	status, hint := "尚未安装", "安装后，从开始菜单的「Codex (PawPeek)」打开客户端。"
	switch {
	case !c.checked:
		status, hint = "未启用", "勾选上方的客户端以接入，取消勾选不会关闭客户端。"
	case c.installed && c.running:
		status, hint = c.message, "可同时接入多个客户端。关闭此窗口不会中断连接。"
		if c.mounted > 0 {
			status = fmt.Sprintf(tr(status), c.mounted)
		}
		if !c.enabled.Load() {
			status = "已隐藏"
		} else if len(c.visibleBar.Load().fields) == 0 {
			hint = "只显示 AI 娘。开启数据栏并勾选字段即可显示用量。"
		}
	case c.installed:
		status, hint = "已安装", "请先退出原客户端，再从开始菜单「Codex (PawPeek)」启动。"
		if c.client == "" {
			hint = "客户端位置已失效，请卸载后重新选择。"
		}
	case c.running:
		status, hint = "已卸载", "数据栏和 AI 娘将移除，连接保留至客户端退出。"
	case c.message == "已卸载":
		status = c.message
	case c.message != "":
		hint = c.message
	}
	status = c.desktop.name + " · " + desktopText(c.desktop.kind, status)
	if t.applying {
		status, hint = tr("正在准备更新…"), "校验完成后将自动替换并重启 PawPeek。"
		if t.permit != nil {
			status, hint = tr("正在等待所有客户端正常退出"), "如客户端已最小化到系统托盘，请从托盘退出。未退出将取消更新。"
		}
	} else if t.afterExit {
		hint = "所有客户端退出后将自动更新 PawPeek。点击「退出时更新」可更改选择。"
	}
	setText(t.path, path)
	setText(t.status, status)
	setText(t.hint, desktopText(c.desktop.kind, hint))
	if c.installed || c.running {
		user.NewProc("ShowWindow").Call(t.choose, 0)
	} else {
		user.NewProc("ShowWindow").Call(t.choose, 5)
	}
}

func (t *installer) show() {
	t.showPicker(0)
	user.NewProc("ShowWindow").Call(t.window, 9)
	user.NewProc("SetForegroundWindow").Call(t.window)
}

func (t *installer) post(fn func()) {
	t.dispatch <- fn
	user.NewProc("PostMessageW").Call(t.window, wmDispatch, 0, 0)
}

func (t *installer) windowProc(window, message, wparam, lparam uintptr) uintptr {
	// MessageBox also dispatches launch messages. Freeze the set of clients
	// until the user has decided whether to close them for an update.
	if (message == wmLaunch || message == wmLaunchOther || message == 0x111) && (t.applying || (t.checking && t.pending != nil)) {
		return 0
	}
	switch message {
	case wmDispatch:
		select {
		case fn := <-t.dispatch:
			fn()
		default:
		}
	case wmLaunch, wmLaunchOther:
		if wparam >= uintptr(len(desktopApps)) || (message == wmLaunch) != (wparam == 0) {
			return 0
		}
		// A modal file picker can still dispatch messages sent by another shortcut.
		if enabled, _, _ := user.NewProc("IsWindowEnabled").Call(window); enabled == 0 {
			return 0
		}
		t.show()
		t.detect(&t.clients[wparam])
		t.start(t.selectClient(int(wparam)))
	case 0x113: // WM_TIMER
		if wparam == updateTimer {
			t.checkUpdates(false)
		} else if wparam == exitTimer && t.permit != nil {
			t.updateFailed(errors.New(tr("仍有客户端尚未退出，已取消本次重启。可以稍后重试。")))
		}
	case 0x1a, 0x31a: // WM_SETTINGCHANGE, WM_THEMECHANGED
		if t.window != 0 && t.theme == 0 {
			t.applyTheme()
		}
	case 0x200, 0x202: // WM_MOUSEMOVE, WM_LBUTTONUP
		if t.drag != nil {
			t.dragFields(image.Pt(int(int16(lparam)), int(int16(lparam>>16))), message == 0x202)
		}
	case 0x215: // WM_CAPTURECHANGED
		if t.drag != nil {
			t.drag = nil
			t.refreshSettings(false)
		}
	case 0x7b: // WM_CONTEXTMENU
		if i := slices.Index(t.editor.colors[:], wparam); i >= 0 && t.picking == styleID {
			t.changeStyle(colorID+uintptr(i), message)
			return 0
		}
		result, _, _ := user.NewProc("DefWindowProcW").Call(window, message, wparam, lparam)
		return result
	case 0x111: // WM_COMMAND
		id := wparam & 0xffff
		if t.picking == styleID {
			if id == doneID || id == 2 {
				t.showPicker(fieldsID)
			} else {
				t.changeStyle(id, wparam>>16)
			}
			return 0
		}
		c := t.current
		switch id {
		case desktopCheckID, desktopCheckID + 1, desktopCheckID + 2:
			c = t.selectClient(int(id - desktopCheckID))
			t.toggleClient(c)
		case actionID, actionID + 1, actionID + 2:
			c = t.selectClient(int(id - actionID))
			if !c.checked || (c.client == "" && !c.running) {
				break
			}
			if c.installed && c.running {
				c.enabled.Store(!c.enabled.Load())
				c.refresh()
				t.render()
			} else if c.installed {
				t.start(c)
			} else if _, err := t.shortcut(c, true); err != nil {
				showMessage(window, tr("无法安装，请检查开始菜单是否已有同名入口。")+"\n"+err.Error())
			} else {
				c.installed = true
				if c.running {
					c.enabled.Store(true)
					c.refresh()
				}
				t.render()
			}
		case uninstallID, uninstallID + 1, uninstallID + 2:
			c = t.selectClient(int(id - uninstallID))
			if c.installed {
				// Recheck ownership in case another program replaced the shortcut.
				_, err := t.shortcut(c, false)
				if err == nil {
					err = os.Remove(t.shortcutPath(c))
				}
				if err != nil && !os.IsNotExist(err) {
					showMessage(window, err.Error())
					break
				}
				c.installed = false
				c.enabled.Store(false)
				c.refresh()
				if !c.running {
					c.message = "已卸载"
					c.selected, c.client = "", c.desktop.findClient("")
				}
				t.render()
			}
		case desktopID, desktopID + 1, desktopID + 2:
			index := int(id - desktopID)
			t.detect(&t.clients[index])
			t.selectClient(index)
		case chooseID:
			if c.installed || c.running {
				break
			}
			if path := chooseClient(window, c.desktop); path != "" {
				client := c.desktop.findClient(path)
				if client == "" {
					message := tr("请选择 Microsoft Store、Program Files 或用户 Programs 目录中的 Codex.exe 或 ChatGPT.exe。")
					if c.desktop.kind != "codex" {
						message = fmt.Sprintf(tr("请选择 Program Files 或用户 Programs 下已安装的 %s。"), c.desktop.name+".exe")
					}
					showMessage(window, message)
					break
				}
				c.client, c.selected = client, client
				t.render()
			}
		case languageID:
			if wparam>>16 != 1 { // CBN_SELCHANGE
				break
			}
			index, _, _ := user.NewProc("SendMessageW").Call(t.languagePicker, 0x147, 0, 0) // CB_GETCURSEL
			if index >= uintptr(len(languageOptions)) || languageOptions[index].code == languagePreference() {
				break
			}
			if err := setLanguagePreference(languageOptions[index].code); err != nil {
				showMessage(window, err.Error())
			}
			t.applyLanguage()
			t.render()
			t.refreshSettings(true)
		case systemID, lightID, darkID:
			theme := uint32(wparam&0xffff) - systemID
			if theme != t.theme {
				saved := writeSetting("Theme", theme)
				t.theme = theme
				t.applyTheme()
				if !saved {
					showMessage(window, tr("无法保存主题设置，仅本次生效。"))
				}
			}
		case hoverID, clickID:
			trigger := uint32(wparam&0xffff) - hoverID
			if trigger != t.popupTrigger.Load() {
				saved := writeSetting("PopupTrigger", trigger)
				t.popupTrigger.Store(trigger)
				t.refreshSettings(true)
				if !saved {
					showMessage(window, tr("无法保存数据弹窗设置，仅本次生效。"))
				}
			}
		case barID:
			t.bar.Hidden = !t.bar.Hidden
			t.applyDataBar(true)
			t.render()
		case pickerID, fieldsID:
			t.showPicker(id)
		case doneID:
			t.showPicker(0)
		case resetID:
			t.bar.Fields = defaultFields
			t.applyDataBar(true)
		case liveActorsID, droolActorsID:
			t.editingDrool = id == droolActorsID
			t.updateEffectButtons()
			t.refreshSettings(false)
		case resetEffectsID:
			if t.editingDrool {
				t.setDroolMask(0)
			} else {
				t.setLiveDisabledMask(0)
			}
		case liveToggleID:
			value := uint32(0)
			if !t.live2D.Load() {
				value = 1
			}
			t.live2D.Store(value != 0)
			t.updateEffectButtons()
			t.refreshSettings(true)
			if !writeSetting("Live2D", value) {
				showMessage(window, tr("无法保存 Live2D 设置，仅本次生效。"))
			}
		case scaleID, resetScaleID:
			send := user.NewProc("SendMessageW")
			percent := uint32(100)
			if id == resetScaleID {
				send.Call(t.scalePicker, 0x14e, (100-minCompanionScale)/companionScaleStep, 0)
			} else {
				if wparam>>16 != 1 { // CBN_SELCHANGE
					break
				}
				index, _, _ := send.Call(t.scalePicker, 0x147, 0, 0) // CB_GETCURSEL
				if index > (maxCompanionScale-minCompanionScale)/companionScaleStep {
					break
				}
				percent = minCompanionScale + uint32(index)*companionScaleStep
			}
			if t.companionScale.Swap(percent) != percent {
				t.refreshSettings(true)
				if !writeSetting("CompanionScale", percent) {
					showMessage(window, tr("无法保存 AI 娘大小，仅本次生效。"))
				}
			}
		case classicID, globalID, chinaID, allID:
			group := uint32(wparam&0xffff) - classicID
			if group != t.companionGroup {
				saved := writeSetting("CompanionGroup", group)
				t.companionGroup = group
				t.applyCompanions()
				if !saved {
					showMessage(window, tr("无法保存伙伴组合设置，仅本次生效。"))
				}
			}
		case doujieID, seedID:
			style := uint32(wparam&0xffff) - doujieID
			if style != t.doubaoStyle {
				saved := writeSetting("DoubaoStyle", style)
				t.doubaoStyle = style
				t.applyCompanions()
				if !saved {
					showMessage(window, tr("无法保存豆包形象设置，仅本次生效。"))
				}
			}
		case updateID:
			t.checkUpdates(true)
		case 2: // IDCANCEL
			if t.drag != nil {
				user.NewProc("ReleaseCapture").Call()
				break
			}
			if t.picking != 0 {
				t.showPicker(0)
				break
			}
			user.NewProc("PostMessageW").Call(window, 0x10, 0, 0)
		default:
			if id >= effectID && id < effectID+uintptr(len(t.effectButtons)) {
				bit := id - effectID
				if !t.editingDrool {
					t.setLiveDisabledMask(t.liveDisabledMask.Load() ^ (1 << bit))
				} else if bit < uintptr(len(companionNames)) {
					t.setDroolMask(t.droolMask ^ (1 << bit))
				}
			} else if id >= fieldID && id < fieldID+uintptr(len(t.fieldRows)) {
				field := &t.bar.Fields[id-fieldID]
				field.Hidden = !field.Hidden
				t.applyDataBar(true)
			} else if id >= styleRowID && id < styleRowID+uintptr(len(t.styleButtons)) {
				t.editor.row = int(id - styleRowID)
				t.showPicker(styleID)
			}
		}
	case 0x10: // WM_CLOSE
		t.showPicker(0)
		if t.anyRunning() || t.manualUpdate {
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
	row := int(button.id) - fieldID
	style := t.bar.Styles[t.bar.Fields[t.editor.row].Key]
	if t.drag != nil && row >= 0 && row == t.drag.to {
		bg, fg = 0xd14f6b, 0xffffff
	}
	if bit := int(button.id) - effectID; bit >= 0 && bit < len(t.effectButtons) && t.effectSelected(bit) {
		bg, fg = 0xd14f6b, 0xffffff
	}
	if index := int(button.id) - desktopID; index >= 0 && index < len(t.clients) && t.current == &t.clients[index] {
		bg, fg = 0xd14f6b, 0xffffff
	}
	switch button.id {
	case liveActorsID, droolActorsID:
		if (button.id == droolActorsID) == t.editingDrool {
			bg, fg = 0xd14f6b, 0xffffff
		}
	case actionID, actionID + 1, actionID + 2, systemID + t.theme, hoverID + t.popupTrigger.Load(), classicID + t.companionGroup, doujieID + t.doubaoStyle:
		bg, fg = 0xd14f6b, 0xffffff
	case showLabelID, boldID, rangeID, fixedID:
		if button.id == showLabelID && !style.HideLabel || button.id == boldID && !style.Regular ||
			button.id == rangeID && !style.Fixed || button.id == fixedID && style.Fixed {
			bg, fg = 0xd14f6b, 0xffffff
		}
	case uninstallID, uninstallID + 1, uninstallID + 2:
		bg, fg = 0xededff, 0x3030bb
		if dark {
			bg, fg = 0x322d51, 0xbebaff
		}
	}
	update := t.updates.Load()
	downloading := button.id == updateID && update != nil && update.Downloaded != nil && update.Total > 0
	if button.state&4 != 0 && !downloading { // ODS_DISABLED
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
	if dark || downloading {
		brush := t.darkBrush
		if !dark {
			brush, _, _ = user.NewProc("GetSysColorBrush").Call(5)
		}
		user.NewProc("FillRect").Call(dc, uintptr(unsafe.Pointer(r)), brush)
	}
	font, _, _ := user.NewProc("SendMessageW").Call(button.window, 0x31, 0, 0)
	gdi.NewProc("SelectObject").Call(dc, font)
	if downloading {
		track, fill := uintptr(0xeee7e5), uintptr(0xd14f6b)
		if dark {
			track, fill = 0x675b56, 0xffacb8
		}
		w, h := uintptr(r.right), uintptr(r.bottom)
		thickness := max(2, h/9)
		y := (h - thickness) / 2
		gdi.NewProc("SetDCBrushColor").Call(dc, track)
		gdi.NewProc("RoundRect").Call(dc, 0, y, w, y+thickness, thickness, thickness)
		if filled := uintptr(*update.Downloaded * int64(w) / update.Total); filled > 0 {
			gdi.NewProc("SetDCBrushColor").Call(dc, fill)
			gdi.NewProc("RoundRect").Call(dc, 0, y, filled, y+thickness, thickness, thickness)
		}
		label := *r
		draw := func(text string, align uintptr) {
			user.NewProc("DrawTextW").Call(dc, uintptr(unsafe.Pointer(wide(text))), ^uintptr(0), uintptr(unsafe.Pointer(&label)), 0x8024|align) // DT_END_ELLIPSIS | DT_SINGLELINE | DT_VCENTER
		}
		label.bottom = int32(y)
		draw(tr("正在下载"), 0)
		gdi.NewProc("SetTextColor").Call(dc, fill)
		draw(fmt.Sprintf("%d%%", *update.Downloaded*100/update.Total), 2)
		gdi.NewProc("SetTextColor").Call(dc, fg)
		label.top, label.bottom = int32(y+thickness), r.bottom
		label.right = r.right * 2 / 5
		draw(update.Latest, 0)
		label.left, label.right = label.right, r.right
		draw(fmt.Sprintf("%.1f / %.1f MB", float64(*update.Downloaded)/1e6, float64(update.Total)/1e6), 2)
		return
	}
	radius := uintptr(r.bottom / 2)
	gdi.NewProc("RoundRect").Call(dc, 0, 0, uintptr(r.right), uintptr(r.bottom), radius, radius)
	var text [128]uint16
	n, _, _ := user.NewProc("GetWindowTextW").Call(button.window, uintptr(unsafe.Pointer(&text[0])), uintptr(len(text)))
	label := *r
	align := uintptr(0x25) // DT_CENTER | DT_VCENTER | DT_SINGLELINE
	if button.id >= classicID && button.id <= allID {
		label.right = r.right * 122 / 436
		if thumb := t.companionPreview(button.id - classicID); thumb != nil {
			// The cached thumbnail fills its row at the largest selectable scale.
			size := thumb.Bounds().Size().Mul(int(t.companionScale.Load())).Div(maxCompanionScale)
			drawPreview(dc, bg, thumb, size, int(r.right+label.right)/2, int(r.bottom)/2)
		}
	} else if button.id >= colorID && button.id < colorID+colorCount {
		h := uintptr(r.bottom)
		rgb := style.rgb(int(button.id-colorID), dark)
		gdi.NewProc("SetDCBrushColor").Call(dc, fg)
		gdi.NewProc("Ellipse").Call(dc, h/3, h/4, h/3+h/2, h*3/4)
		inset := max(1, h/24)
		gdi.NewProc("SetDCBrushColor").Call(dc, uintptr(bits.ReverseBytes32(rgb)>>8))
		gdi.NewProc("Ellipse").Call(dc, h/3+inset, h/4+inset, h/3+h/2-inset, h*3/4-inset)
		label.left = r.bottom * 5 / 6
	} else if button.id == pickerID && t.pickerIcon != nil {
		drawPreview(dc, bg, t.pickerIcon, t.pickerIcon.Bounds().Size(), int(r.bottom), int(r.bottom)/2)
		label.left = r.bottom * 3 / 2
	} else if button.id == barID || button.id == liveToggleID {
		h := uintptr(r.bottom)
		x, enabled := h*5/4, !t.bar.Hidden
		if button.id == liveToggleID {
			x, enabled = h/3, t.live2D.Load()
		}
		track, offset := uintptr(0x888888), h/16
		if enabled {
			track, offset = 0xd14f6b, h*9/16
		}
		gdi.NewProc("SetDCBrushColor").Call(dc, track)
		gdi.NewProc("RoundRect").Call(dc, x, h/4, x+h, h*3/4, h/2, h/2)
		gdi.NewProc("SetDCBrushColor").Call(dc, 0xffffff)
		gdi.NewProc("Ellipse").Call(dc, x+offset, h*5/16, x+offset+h*3/8, h*11/16)
		label.left = r.bottom * 5 / 4
	} else if row >= 0 && row < len(t.fieldRows) {
		bar := t.bar
		if t.drag != nil && t.drag.to >= 0 {
			bar.move(t.drag.from, t.drag.to)
			n = uintptr(copy(text[:], utf16.Encode([]rune(tr(bar.Fields[row].title)))))
		}
		field := bar.Fields[row]
		if _, customized := bar.Styles[field.Key]; customized {
			field.example = "已自定义"
		}
		drawFieldMarks(dc, bg, fg, uintptr(r.right), uintptr(r.bottom), field.Hidden || !t.current.desktop.supports(field.Key))
		label.left, label.right = r.bottom*3/2, r.right-r.bottom*3/2
		user.NewProc("DrawTextW").Call(dc, uintptr(unsafe.Pointer(wide(tr(field.example)))), ^uintptr(0), uintptr(unsafe.Pointer(&label)), 0x26)
		align = 0x24
	}
	user.NewProc("DrawTextW").Call(dc, uintptr(unsafe.Pointer(&text[0])), n, uintptr(unsafe.Pointer(&label)), align)
	if button.state&0x10 != 0 && button.state&0x200 == 0 { // ODS_FOCUS
		user.NewProc("DrawFocusRect").Call(dc, uintptr(unsafe.Pointer(r)))
	}
}

func drawPreview(dc, bg uintptr, thumb *image.RGBA, size image.Point, cx, cy int) {
	frame := image.NewRGBA(image.Rectangle{Max: size})
	background := image.NewUniform(color.RGBA{R: byte(bg), G: byte(bg >> 8), B: byte(bg >> 16), A: 255})
	draw.Draw(frame, frame.Bounds(), background, image.Point{}, draw.Src)
	draw.ApproxBiLinear.Scale(frame, frame.Bounds(), thumb, thumb.Bounds(), draw.Over, nil)
	// GDI takes a top-down 32-bit BGR bitmap with a BITMAPINFOHEADER.
	for i := 0; i < len(frame.Pix); i += 4 {
		frame.Pix[i], frame.Pix[i+2] = frame.Pix[i+2], frame.Pix[i]
	}
	w, h := frame.Bounds().Dx(), frame.Bounds().Dy()
	header := [10]int32{40, int32(w), -int32(h), 1 | 32<<16}
	gdi.NewProc("SetDIBitsToDevice").Call(dc, uintptr(cx-w/2), uintptr(cy-h/2), uintptr(w), uintptr(h),
		0, 0, 0, uintptr(h), uintptr(unsafe.Pointer(&frame.Pix[0])), uintptr(unsafe.Pointer(&header)), 0)
}

func (t *installer) start(c *desktopConnection) {
	if !c.checked || !c.installed || c.running || t.applying || (t.checking && t.pending != nil) {
		return
	}
	client := c.desktop.findClient(c.selected)
	if client == "" {
		c.client = ""
		t.render()
		t.show()
		return
	}
	c.client, c.running, c.message, c.mounted = client, true, "正在打开 Codex…", 0
	c.enabled.Store(true)
	t.render()
	go func() {
		err := t.runClient(c, client, func(status string, mounted int) {
			t.post(func() {
				if status != "" {
					c.message, c.mounted = status, mounted
					t.render()
				}
			})
		})
		t.post(func() {
			c.running, c.mounted = false, 0
			c.enabled.Store(false)
			c.closeRequested.Store(false)
			if !c.installed {
				c.message = "已卸载"
				c.selected, c.client = "", c.desktop.findClient("")
			}
			if t.clientExitedForUpdate(err) {
				return
			}
			t.render()
			if err != nil && c.installed && c.checked {
				t.show()
				showMessage(t.window, c.desktop.name+"\n"+err.Error())
			} else {
				t.quitIfIdle()
			}
		})
	}()
}

func (t *installer) anyRunning() bool {
	for i := range t.clients {
		if t.clients[i].running {
			return true
		}
	}
	return false
}

func (t *installer) quitIfIdle() {
	if !t.anyRunning() && !t.manualUpdate {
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
	setText(t.update, tr("检查中…"))
	go func() {
		pending, err := t.checkForUpdates(manual)
		t.post(func() {
			if update := t.updates.Load(); update != nil && update.Downloaded != nil {
				t.updates.Store(&updateStatus{Current: version, Latest: update.Latest, Busy: true})
				t.layoutUpdate(false)
				if err != nil {
					setText(t.update, tr("下载失败"))
				} else {
					setText(t.update, tr("重启并更新"))
				}
			}
			if pending != nil {
				t.pending = pending
				t.askUpdate()
				return
			}
			if manual && (err != nil || t.updates.Load() == nil) {
				message := tr("已是最新版本") + " " + version
				if err != nil {
					message = updateErrorText(err)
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
	if update := t.updates.Load(); update != nil {
		t.updates.Store(&updateStatus{Current: version, Latest: update.Latest})
	}
	t.renderUpdate()
	user.NewProc("EnableWindow").Call(t.update, 1)
	t.quitIfIdle()
}

func (t *installer) renderUpdate() {
	label := "检查更新"
	if update := t.updates.Load(); update != nil && update.Downloaded != nil && update.Total > 0 {
		setText(t.update, fmt.Sprintf(tr("正在下载 %d%%"), *update.Downloaded*100/update.Total))
		return
	} else if t.checking {
		label = "检查中…"
	} else if update != nil {
		label = "发现新版"
	}
	if t.pending != nil {
		label = "重启并更新"
		if t.afterExit {
			label = "退出时更新"
		}
	}
	setText(t.update, tr(label))
}
