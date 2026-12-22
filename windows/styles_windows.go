package main

import (
	"fmt"
	"math/bits"
	"strconv"
	"strings"
	"syscall"
	"unsafe"
)

type fieldStyle struct {
	Value     string `json:"value,omitempty"`
	Label     string `json:"label,omitempty"`
	IconColor string `json:"iconColor,omitempty"`
	IconSize  int    `json:"iconSize,omitempty"`
	Empty     string `json:"empty,omitempty"`
	Good      string `json:"good,omitempty"`
	Warn      string `json:"warn,omitempty"`
	Bad       string `json:"bad,omitempty"`
	Icon      string `json:"icon,omitempty"`
	Text      string `json:"text,omitempty"`
	HideLabel bool   `json:"hideLabel,omitempty"`
	Regular   bool   `json:"regular,omitempty"`
	Fixed     bool   `json:"fixed,omitempty"`
	Low       int    `json:"low,omitempty"`
	High      int    `json:"high,omitempty"`
}

const (
	minIconSize = 8
	maxIconSize = 20
)

const (
	valueColor = iota
	labelColor
	iconColor
	emptyColor
	goodColor
	warnColor
	badColor
	colorCount
)

func (s *fieldStyle) colors() [colorCount]*string {
	return [colorCount]*string{&s.Value, &s.Label, &s.IconColor, &s.Empty, &s.Good, &s.Warn, &s.Bad}
}

func (s fieldStyle) iconIndex() int {
	if s.Icon == "none" {
		return 1
	}
	for i, field := range defaultFields {
		if s.Icon == field.Key {
			return i + 2
		}
	}
	return 0
}

func (s fieldStyle) thresholds(key string) (int, int) {
	if s.Low == 0 {
		s.Low = 70
		if key == "cache" {
			s.Low = 50
		}
	}
	if s.High == 0 {
		s.High = 90
	}
	return s.Low, s.High
}

func (s fieldStyle) normalized(key string) fieldStyle {
	for _, color := range s.colors() {
		if len(*color) != 7 || (*color)[0] != '#' {
			*color = ""
		} else if _, err := strconv.ParseUint((*color)[1:], 16, 24); err != nil {
			*color = ""
		}
	}
	if s.iconIndex() == 0 {
		s.Icon = ""
	}
	if s.IconSize < minIconSize || s.IconSize > maxIconSize {
		s.IconSize = 0
	}
	text := []rune(strings.TrimSpace(s.Text))
	s.Text = string(text[:min(len(text), 4)])
	if key != "cache" && key != "context" && key != "contextTokens" {
		s.Fixed, s.Low, s.High = false, 0, 0
		s.Good, s.Warn, s.Bad = "", "", ""
	} else {
		low, high := s.thresholds(key)
		defaultLow, defaultHigh := fieldStyle{}.thresholds(key)
		if low <= 0 || low >= high || high >= 100 || (low == defaultLow && high == defaultHigh) {
			s.Low, s.High = 0, 0
		}
	}
	return s
}

const styleRowID = 130

const (
	styleID = 140 + iota
	resetStyleID
	textID
	showLabelID
	boldID
	iconID
	iconSizeID
	rangeID
	fixedID
	lowID
	highID
	colorID // consecutive IDs in colors() order
)

type styleEditor struct {
	row                         int
	loading                     bool
	controls, ranges            []uintptr
	title, text, icon, iconSize uintptr
	low, high, hint             uintptr
	modes                       [2]uintptr
	colors                      [colorCount]uintptr
	custom                      [16]uint32
}

func (e *styleEditor) addControls(add func(string, string, uintptr, uintptr, uintptr, int, int, int, int) uintptr, title, bold, body, button uintptr) {
	e.title = add("STATIC", "", 0, 0, title, 24, 18, 320, 34)
	add("BUTTON", "恢复本项", button, resetStyleID, body, 352, 444, 108, 32)
	add("STATIC", "标签文字", 0, 0, bold, 24, 76, 90, 22)
	const edit = 0x810080 // WS_BORDER | WS_TABSTOP | ES_AUTOHSCROLL
	e.text = add("EDIT", "", edit, textID, body, 120, 74, 108, 26)
	send := user.NewProc("SendMessageW")
	send.Call(e.text, 0xc5, 8, 0) // Four Unicode code points may use eight UTF-16 units.
	add("BUTTON", "显示标签", button, showLabelID, body, 236, 70, 108, 32)
	add("BUTTON", "数值加粗", button, boldID, body, 352, 70, 108, 32)
	add("STATIC", "最多 4 个字符，留空使用默认标签。", 0, 0, body, 120, 104, 340, 40)
	add("STATIC", "字段图标", 0, 0, bold, 24, 146, 90, 22)
	const combo = 0x210003 // WS_VSCROLL | WS_TABSTOP | CBS_DROPDOWNLIST
	e.icon = add("COMBOBOX", "", combo, iconID, body, 120, 144, 188, 246)
	add("STATIC", "大小", 0, 0, bold, 320, 146, 52, 22)
	e.iconSize = add("COMBOBOX", "", combo, iconSizeID, body, 374, 144, 86, 246)
	add("STATIC", "基础颜色", 0, 0, bold, 24, 192, 90, 22)
	for i, name := range [...]string{"标签", "图标", "空值"} {
		e.colors[labelColor+i] = add("BUTTON", name, button, colorID+labelColor+uintptr(i), body, 120+i*116, 186, 108, 32)
	}
	add("STATIC", "数值颜色", 0, 0, bold, 24, 240, 90, 22)
	e.colors[valueColor] = add("BUTTON", "数值", button, colorID+valueColor, body, 120, 234, 108, 32)
	e.modes[0] = add("BUTTON", "按区间", button, rangeID, body, 236, 234, 108, 32)
	e.modes[1] = add("BUTTON", "固定颜色", button, fixedID, body, 352, 234, 108, 32)
	add("STATIC", "点击色块选择颜色，右键单击可恢复该颜色的主题默认值。", 0, 0, body, 24, 420, 436, 24)
	add("STATIC", "修改即时生效，仅影响当前字段。", 0, 0, body, 24, 448, 320, 40)
	first := len(e.controls)
	add("STATIC", "区间阈值", 0, 0, bold, 24, 290, 90, 22)
	e.low = add("EDIT", "", edit|0x2002, lowID, body, 120, 288, 68, 26) // ES_NUMBER | ES_RIGHT
	add("STATIC", "%", 0, 0, body, 194, 290, 20, 22)
	e.high = add("EDIT", "", edit|0x2002, highID, body, 236, 288, 68, 26)
	add("STATIC", "%", 0, 0, body, 310, 290, 20, 22)
	for _, handle := range []uintptr{e.low, e.high} {
		send.Call(handle, 0xc5, 2, 0) // EM_SETLIMITTEXT
	}
	add("STATIC", "分档颜色", 0, 0, bold, 24, 342, 90, 22)
	for i := 0; i < 3; i++ {
		e.colors[goodColor+i] = add("BUTTON", "", button, colorID+goodColor+uintptr(i), body, 120+i*116, 336, 108, 32)
	}
	e.hint = add("STATIC", "", 0, 0, body, 24, 378, 436, 40)
	e.ranges = e.controls[first:]
}

func (t *installer) loadStyle() {
	e := &t.editor
	field := t.bar.Fields[e.row]
	s := t.bar.Styles[field.Key]
	e.loading = true // SetWindowText also sends EN_CHANGE.
	defer func() { e.loading = false }()
	setText(e.title, fmt.Sprintf(tr("%s样式"), tr(field.title)))
	setText(e.text, s.Text)
	contextField := field.Key == "context" || field.Key == "contextTokens"
	send := user.NewProc("SendMessageW")
	send.Call(e.icon, 0x14b, 0, 0) // CB_RESETCONTENT
	icons := []string{tr("自动"), tr("不显示图标")}
	for i, name := range [...]string{"波形", "秒表", "缓存", "叠层", "对话框", "饼图", "上箭头", "下箭头", "双向箭头", "向内箭头"} {
		if contextField && defaultFields[i].Key == "context" {
			name = "进度环"
		}
		icons = append(icons, tr(name)+" · "+tr(defaultFields[i].title))
	}
	for _, name := range icons {
		send.Call(e.icon, 0x143, 0, uintptr(unsafe.Pointer(wide(name)))) // CB_ADDSTRING
	}
	send.Call(e.icon, 0x14e, uintptr(s.iconIndex()), 0) // CB_SETCURSEL
	send.Call(e.iconSize, 0x14b, 0, 0)
	send.Call(e.iconSize, 0x143, 0, uintptr(unsafe.Pointer(wide(tr("自动")))))
	for size := minIconSize; size <= maxIconSize; size++ {
		send.Call(e.iconSize, 0x143, 0, uintptr(unsafe.Pointer(wide(strconv.Itoa(size)+" px"))))
	}
	send.Call(e.iconSize, 0x14e, uintptr(max(0, s.IconSize-minIconSize+1)), 0)
	t.updateIconControls()
	low, high := s.thresholds(field.Key)
	setText(e.low, strconv.Itoa(low))
	setText(e.high, strconv.Itoa(high))
	dynamic := field.Key == "cache" || contextField
	visibility := user.NewProc("ShowWindow")
	for _, mode := range e.modes {
		if dynamic {
			visibility.Call(mode, 5)
		} else {
			visibility.Call(mode, 0)
		}
	}
	enabled, show := uintptr(1), uintptr(0)
	if dynamic && !s.Fixed {
		enabled, show = 0, 5
	}
	user.NewProc("EnableWindow").Call(e.colors[valueColor], enabled)
	for _, control := range e.ranges {
		visibility.Call(control, show)
	}
	e.updateRanges(field.Key, low, high)
}

func (t *installer) updateIconControls() {
	e := &t.editor
	key := t.bar.Fields[e.row].Key
	icon := t.bar.Styles[key].Icon
	visible := icon != "none"
	if icon == "" {
		visible = key == "tps" || key == "input" || key == "output" || key == "contextTokens"
		if key == "context" {
			for _, f := range t.bar.Fields {
				if f.Key == "contextTokens" {
					visible = f.Hidden
					break
				}
			}
		}
	}
	enabled := uintptr(0)
	if visible {
		enabled = 1
	}
	enable := user.NewProc("EnableWindow")
	enable.Call(e.iconSize, enabled)
	enable.Call(e.colors[iconColor], enabled)
}

func (e *styleEditor) updateRanges(key string, low, high int) {
	if key == "cache" {
		setText(e.hint, tr("按缓存命中率分档。"))
		setText(e.colors[goodColor], fmt.Sprintf("≥ %d%%", high))
		setText(e.colors[warnColor], fmt.Sprintf("%d–<%d%%", low, high))
		setText(e.colors[badColor], fmt.Sprintf("< %d%%", low))
	} else {
		setText(e.hint, tr("按上下文占用率分档。"))
		setText(e.colors[goodColor], fmt.Sprintf("< %d%%", low))
		setText(e.colors[warnColor], fmt.Sprintf("%d–%d%%", low, high))
		setText(e.colors[badColor], fmt.Sprintf("> %d%%", high))
	}
}

func (s fieldStyle) rgb(index int, dark bool) uint32 {
	if color := *s.colors()[index]; color != "" {
		rgb, _ := strconv.ParseUint(color[1:], 16, 24)
		return uint32(rgb)
	}
	// Swatches follow the current Pixel.js theme until the user picks a color.
	if dark {
		return [colorCount]uint32{0xf5f5f8, 0xc2c5d0, 0xc2c5d0, 0xaeb1bf, 0x65dda4, 0xffca69, 0xff8589}[index]
	}
	return [colorCount]uint32{0x20252b, 0x606772, 0x606772, 0x858a91, 0x219b61, 0xaf7600, 0xce2e33}[index]
}

func (t *installer) chooseColor(rgb uint32) (string, bool) {
	dialog := commonDialog(t.window)
	if dialog == nil {
		return "", false
	}
	var choice struct { // CHOOSECOLORW uses COLORREF (0x00BBGGRR).
		size                 uint32
		owner, instance      uintptr
		result               uint32
		custom               *uint32
		flags                uint32
		data, hook, template uintptr
	}
	choice.size = uint32(unsafe.Sizeof(choice))
	choice.owner, choice.custom = t.window, &t.editor.custom[0]
	choice.flags, choice.result = 3, bits.ReverseBytes32(rgb)>>8 // CC_RGBINIT | CC_FULLOPEN
	if ok, _, _ := dialog.NewProc("ChooseColorW").Call(uintptr(unsafe.Pointer(&choice))); ok != 0 {
		return fmt.Sprintf("#%06X", bits.ReverseBytes32(choice.result)>>8), true
	}
	if code, _, _ := dialog.NewProc("CommDlgExtendedError").Call(); code != 0 {
		showMessage(t.window, tr("无法打开颜色选择器。"))
	}
	return "", false
}

func (t *installer) changeStyle(id, notification uintptr) {
	e := &t.editor
	if e.loading {
		return
	}
	key := t.bar.Fields[e.row].Key
	s := t.bar.Styles[key]
	switch id {
	case resetStyleID:
		s = fieldStyle{}
	case showLabelID:
		s.HideLabel = !s.HideLabel
	case boldID:
		s.Regular = !s.Regular
	case fixedID, rangeID:
		s.Fixed = id == fixedID
	case iconSizeID:
		if notification != 1 { // CBN_SELCHANGE
			return
		}
		index, _, _ := user.NewProc("SendMessageW").Call(e.iconSize, 0x147, 0, 0) // CB_GETCURSEL
		if index > maxIconSize-minIconSize+1 {
			return
		}
		s.IconSize = 0
		if index != 0 {
			s.IconSize = int(index) + minIconSize - 1
		}
	case iconID:
		if notification != 1 { // CBN_SELCHANGE
			return
		}
		index, _, _ := user.NewProc("SendMessageW").Call(e.icon, 0x147, 0, 0) // CB_GETCURSEL
		switch {
		case index == 0:
			s.Icon = ""
		case index == 1:
			s.Icon = "none"
		case index < uintptr(len(defaultFields)+2):
			s.Icon = defaultFields[index-2].Key
		}
	case textID, lowID, highID:
		if id == textID && notification == 0x200 { // EN_KILLFOCUS
			// Avoid replacing the edit buffer while an IME is composing text.
			e.loading = true
			setText(e.text, s.Text)
			e.loading = false
			return
		}
		if notification != 0x300 { // EN_CHANGE
			return
		}
		read := func(handle uintptr) string {
			var buf [16]uint16
			user.NewProc("GetWindowTextW").Call(handle, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
			return syscall.UTF16ToString(buf[:])
		}
		if id == textID {
			s.Text = read(e.text)
		} else {
			s.Low, _ = strconv.Atoi(read(e.low))
			s.High, _ = strconv.Atoi(read(e.high))
			if s.Low <= 0 || s.Low >= s.High || s.High >= 100 {
				setText(e.hint, tr("请输入两个递增的整数（1–99），当前仍使用上一次有效的阈值。"))
				return
			}
			e.updateRanges(key, s.Low, s.High)
		}
	default:
		if id < colorID || id >= colorID+colorCount {
			return
		}
		i := int(id - colorID)
		color := ""
		if notification != 0x7b { // WM_CONTEXTMENU restores one theme color.
			var ok bool
			color, ok = t.chooseColor(s.rgb(i, t.appearance.Load() == "dark"))
			if !ok {
				return
			}
		}
		*s.colors()[i] = color
	}
	s = s.normalized(key)
	if s != t.bar.Styles[key] {
		if s == (fieldStyle{}) {
			delete(t.bar.Styles, key)
		} else {
			t.bar.Styles[key] = s
		}
		t.applyDataBar(true)
	}
	if id == iconID {
		t.updateIconControls()
	} else if id == resetStyleID || id == fixedID || id == rangeID {
		t.loadStyle()
	}
}
