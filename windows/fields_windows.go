package main

import (
	"encoding/json"
	"fmt"
	"image"
	"syscall"
	"unsafe"
)

type barField struct {
	Key            string
	Hidden         bool `json:",omitempty"`
	title, example string
}

var defaultFields = [...]barField{
	{"tps", false, "输出速度", "46 TPS"}, {"firstReplyMs", false, "首字延迟", "首字 0.8s"},
	{"cache", false, "缓存命中率", "缓存 99%"}, {"sessionTokens", false, "累计用量", "已用 2.4M"},
	{"contextTokens", false, "上下文用量", "上下文 80k"}, {"context", false, "上下文占用率", "63%"},
	{"input", false, "输入量", "↑ 8k"}, {"output", false, "输出量", "↓ 1k"},
	{"turns", false, "对话轮数", "轮次 13"}, {"compactions", false, "上下文压缩次数", "压缩 3"},
}

type dataBar struct {
	Hidden bool
	Fields [len(defaultFields)]barField
	Styles map[string]fieldStyle `json:",omitempty"`
}

func readDataBar() dataBar {
	var buf [8192]uint16 // Includes all styles and escaped labels.
	size := uint32(unsafe.Sizeof(buf))
	code, _, _ := regGetValue.Call(syscall.HKEY_CURRENT_USER,
		uintptr(unsafe.Pointer(wide(settingsKey))), uintptr(unsafe.Pointer(wide("DataBar"))),
		2, 0, uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size))) // RRF_RT_REG_SZ
	if code != 0 {
		return decodeDataBar(nil)
	}
	return decodeDataBar([]byte(syscall.UTF16ToString(buf[:])))
}

func decodeDataBar(data []byte) dataBar {
	bar := dataBar{Fields: defaultFields, Styles: make(map[string]fieldStyle)}
	var saved dataBar
	if json.Unmarshal(data, &saved) != nil {
		return bar
	}
	bar.Hidden = saved.Hidden
	// Keep known fields once in saved order, then append any new defaults.
	remaining := make(map[string]barField)
	for _, f := range defaultFields {
		remaining[f.Key] = f
		if s := saved.Styles[f.Key].normalized(f.Key); s != (fieldStyle{}) {
			bar.Styles[f.Key] = s
		}
	}
	row := 0
	for _, f := range append(saved.Fields[:], defaultFields[:]...) {
		if field, ok := remaining[f.Key]; ok {
			field.Hidden = f.Hidden
			bar.Fields[row] = field
			row++
			delete(remaining, f.Key)
		}
	}
	return bar
}

type barSnapshot struct {
	fields []string
	styles map[string]fieldStyle
}

func (app desktopApp) supports(key string) bool {
	switch app.kind {
	case "antigravity":
		if key == "output" || key == "compactions" {
			return true
		}
		fallthrough
	case "deepseek":
		return key == "cache" || key == "sessionTokens" || key == "contextTokens" ||
			key == "context" || key == "input" || key == "turns"
	default:
		return true
	}
}

func (bar *dataBar) snapshot(app desktopApp) *barSnapshot {
	visible := make([]string, 0, len(bar.Fields))
	styles := make(map[string]fieldStyle)
	for _, field := range bar.Fields {
		if bar.Hidden || field.Hidden || !app.supports(field.Key) {
			continue
		}
		visible = append(visible, field.Key)
		if style, ok := bar.Styles[field.Key]; ok {
			styles[field.Key] = style
		}
	}
	return &barSnapshot{visible, styles}
}

func (t *installer) applyDataBar(save bool) {
	visible, supported := 0, 0
	enable := user.NewProc("EnableWindow")
	for i, field := range t.bar.Fields {
		var enabled uintptr
		if t.current.desktop.supports(field.Key) {
			supported++
			enabled = 1
			if !field.Hidden {
				visible++
			}
		}
		enable.Call(t.fieldRows[i], enabled)
		enable.Call(t.styleButtons[i], enabled)
		setText(t.fieldRows[i], tr(field.title))
	}
	setText(t.fieldsButton, fmt.Sprintf(tr("显示字段（%d/%d）…"), visible, supported))
	if t.bar.Hidden {
		setText(t.barToggle, tr("已关闭"))
		visible = 0
	} else {
		setText(t.barToggle, tr("已开启"))
	}
	if visible == 0 {
		setText(t.fieldSummary, tr("当前仅显示 AI 娘"))
	} else {
		setText(t.fieldSummary, fmt.Sprintf(tr("已选 %d 项"), visible))
	}
	// Each pipe sees one immutable revision filtered by its own client.
	for i := range t.clients {
		c := &t.clients[i]
		c.visibleBar.Store(t.bar.snapshot(c.desktop))
	}
	t.refreshSettings(save)
	if save {
		data, _ := json.Marshal(t.bar)
		buf, _ := syscall.UTF16FromString(string(data))
		code, _, _ := shSetValue.Call(syscall.HKEY_CURRENT_USER,
			uintptr(unsafe.Pointer(wide(settingsKey))), uintptr(unsafe.Pointer(wide("DataBar"))),
			syscall.REG_SZ, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)*2))
		if code != 0 {
			showMessage(t.window, tr("无法保存数据栏设置，仅本次生效。"))
		}
	}
}

func (bar *dataBar) move(from, to int) {
	fields := bar.Fields[:]
	field := fields[from]
	if from < to {
		copy(fields[from:to], fields[from+1:to+1])
	} else {
		copy(fields[to+1:from+1], fields[to:from])
	}
	fields[to] = field
}

type fieldDrag struct {
	from, to int
	moved    bool
}

func (t *installer) dragFields(point image.Point, drop bool) {
	drag := t.drag
	target := -1
	for i, bounds := range t.fieldBounds {
		if point.In(bounds) {
			target = i
			break
		}
	}
	if !drop {
		if target != drag.to {
			drag.to, drag.moved = target, true
			t.refreshSettings(false)
		}
		return
	}
	t.drag = nil
	user.NewProc("ReleaseCapture").Call()
	if target >= 0 && target != drag.from {
		t.bar.move(drag.from, target)
		user.NewProc("SetFocus").Call(t.fieldRows[target])
		t.applyDataBar(true)
	} else if target == drag.from && !drag.moved {
		user.NewProc("SendMessageW").Call(t.fieldRows[target], 0xf5, 0, 0) // BM_CLICK
	} else {
		t.refreshSettings(false)
	}
}

func drawFieldMarks(dc, bg, fg, w, h uintptr, hidden bool) {
	brush := gdi.NewProc("SetDCBrushColor")
	rect := gdi.NewProc("RoundRect")
	brush.Call(dc, fg)
	for _, y := range []uintptr{h / 3, h / 2, h * 2 / 3} {
		rect.Call(dc, w-h, y, w-h/2, y+max(2, h/16), 2, 2)
	}
	brush.Call(dc, 0xd14f6b)
	if hidden || bg == 0xd14f6b {
		brush.Call(dc, fg)
	}
	rect.Call(dc, h/2, h/4, h, 3*h/4, h/6, h/6)
	if hidden {
		inset := max(1, h/20)
		brush.Call(dc, bg)
		rect.Call(dc, h/2+inset, h/4+inset, h-inset, 3*h/4-inset, h/8, h/8)
	} else {
		mark := [4]int32{int32(h / 2), 0, int32(h), int32(h)}
		ink := uintptr(0xffffff)
		if bg == 0xd14f6b {
			ink = bg
		}
		gdi.NewProc("SetTextColor").Call(dc, ink)
		user.NewProc("DrawTextW").Call(dc, uintptr(unsafe.Pointer(wide("√"))), 1, uintptr(unsafe.Pointer(&mark)), 0x25)
		gdi.NewProc("SetTextColor").Call(dc, fg)
	}
}
