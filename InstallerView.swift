import SwiftUI

struct InstallerView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var updates: UpdateChecker
    let icon: NSImage
    let companions: [String: NSImage]
    @State private var showingCompanions = false
    @State private var showingFields = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var green: Color { scheme == .dark ? Color(red: 0.42, green: 0.87, blue: 0.65) : Color(red: 0.08, green: 0.47, blue: 0.28) }
    private let violet = Color(red: 0.42, green: 0.31, blue: 0.82)
    private var accent: Color { scheme == .dark ? Color(red: 0.73, green: 0.65, blue: 1) : violet }

    private var selectionTitle: String {
        let group = controller.companionGroup
        let style = group.includesDoubao ? " · " + controller.doubaoStyle.title : ""
        let count = tr("{n} 人").replacingOccurrences(of: "{n}", with: String(group.label.count))
        return "\(group.label.title) · \(count)" + style
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: icon).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("PawPeek").font(.system(size: 21, weight: .bold, design: .rounded))
                        Text("v" + updates.version).font(.caption).foregroundStyle(.secondary)
                    }
                    Picker(tr("用量预览"), selection: Binding(get: { controller.desktop }, set: controller.selectDesktop)) {
                        ForEach(DesktopClient.allCases, id: \.self) { client in Text(client.name).tag(client) }
                    }
                    .controlSize(.small).fixedSize()
                    .help(tr("仅切换预览，不影响已接入的客户端。"))
                }
                Spacer()
                if let download = updates.download {
                    downloadProgress(download)
                } else if updates.available {
                    Button(action: updates.checkNow) {
                        HStack(spacing: 7) {
                            let arrow = Image(systemName: "arrow.triangle.2.circlepath").accessibilityHidden(true)
                            if let start = updates.checkingSince, !reduceMotion {
                                TimelineView(.animation(minimumInterval: 1.0 / 30)) { frame in
                                    arrow.rotationEffect(.degrees(frame.date.timeIntervalSince(start) * 400))
                                }
                            } else {
                                arrow
                            }
                            Text(updates.title).frame(minWidth: 60)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 5)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .modifier(InstallerFocus(color: accent))
                    .disabled(updates.busy || controller.busy)
                }
            }

            VStack(spacing: -2) {
                CompanionPreview(group: controller.companionGroup, style: controller.doubaoStyle,
                                 droolMask: controller.droolMask, companions: companions,
                                 scale: controller.companionScale, maxWidth: 412)
                    .frame(height: 58, alignment: .bottom).zIndex(1)
                preview
                    .id(controller.language)
                    .frame(maxWidth: .infinity).padding(.horizontal, 10).frame(height: 36)
                    .background(Color.white.opacity(scheme == .dark ? 0.07 : 0.9), in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(accent.opacity(0.3)))
                    .shadow(color: violet.opacity(0.09), radius: 9, y: 4)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(tr("输入框效果预览"))
            .help(controller.displayMeter.visible.isEmpty ? tr("AI 娘直接趴在输入框上") : controller.desktop.text("示例数据，实际用量会显示在 Codex 输入框上方"))
            .padding(.top, 16).padding(.bottom, 14)

            HStack(spacing: 8) {
                Image(systemName: "globe").frame(width: 16)
                Text(tr("语言")).font(.system(size: 13, weight: .medium))
                Spacer()
                Picker(tr("语言"), selection: $controller.language) {
                    ForEach(languageOptions, id: \.code) { option in
                        Text(option.code == "system" ? tr("跟随系统") : option.name).tag(option.code)
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 174, alignment: .trailing)
                .disabled(controller.busy)
            }
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled").frame(width: 16)
                Text(tr("主题")).font(.system(size: 13, weight: .medium))
                Spacer()
                Picker(tr("主题"), selection: $controller.theme) {
                    ForEach(PawPeekTheme.allCases, id: \.self) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
                .disabled(controller.busy)
            }
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis").frame(width: 16)
                Text(tr("显示数据栏")).font(.system(size: 13, weight: .medium))
                Toggle(tr("显示数据栏"), isOn: $controller.meter.showBar)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                Spacer()
                if controller.displayMeter.visible.isEmpty {
                    Text(tr("仅显示 AI 娘")).font(.caption).foregroundStyle(.secondary)
                }
                Button(tr("显示字段") + " (\(controller.displayMeter.selected.count)/\(MeterField.allCases.filter(controller.desktop.supports).count))…") {
                    showingFields = true
                }
                .foregroundStyle(accent)
                .sheet(isPresented: $showingFields) {
                    FieldChooser(controller: controller, accent: accent)
                }
            }
            .disabled(controller.busy)
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "cursorarrow").frame(width: 16)
                Text(tr("数据弹窗")).font(.system(size: 13, weight: .medium))
                Spacer()
                Picker(tr("数据弹窗"), selection: $controller.popupTrigger) {
                    Text(tr("悬浮显示")).tag(PopupTrigger.hover)
                    Text(tr("点击显示")).tag(PopupTrigger.click)
                }
                .labelsHidden().pickerStyle(.segmented)
                .disabled(controller.busy || controller.meter.visible.isEmpty)
            }
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                CompanionIcon().frame(width: 16).padding(.trailing, 3)
                Text(tr("AI 娘选择")).font(.system(size: 13, weight: .medium))
                Spacer()
                Button { showingCompanions = true } label: {
                    HStack(spacing: 12) {
                        Text(selectionTitle).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        Text(tr("预览与选择…")).foregroundStyle(accent).fixedSize()
                    }
                }
                .disabled(controller.busy)
                .sheet(isPresented: $showingCompanions) {
                    CompanionChooser(controller: controller, companions: companions, accent: accent)
                }
            }
            .padding(.bottom, 18)

            Divider()
            HStack(spacing: 8) {
                Text(tr("接入客户端（可多选）")).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                if controller.installed {
                    Button(tr("卸载"), role: .destructive) { controller.setInstalled(false) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).font(.caption)
                        .disabled(controller.busy)
                } else {
                    Button(tr("安装")) { controller.setInstalled(true) }
                        .disabled(controller.busy || controller.selectedClients.isEmpty)
                }
            }
            .padding(.top, 12).padding(.bottom, 4)
            ForEach(controller.connections) { connection in
                DesktopRow(controller: controller, connection: connection, violet: violet, accent: accent, green: green)
                    .padding(.vertical, 6)
            }
            if !controller.notice.isEmpty {
                Text(tr(controller.notice)).font(.caption).foregroundStyle(.secondary).padding(.top, 5)
            }
            Text(tr(controller.installed ? "取消勾选不会关闭客户端。关闭此窗口不会中断连接。" : "安装后会添加一个登录项。从 Dock 打开已勾选的客户端时，它会自动重开一次。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        }
        .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 26)
        .frame(width: 484)
        .background(LinearGradient(colors: [violet.opacity(0.055), .clear], startPoint: .top, endPoint: .bottom))
        .background(.background)
    }

    private func downloadProgress(_ download: UpdateDownload) -> some View {
        let bytes = Int64(clamping: download.downloaded).formatted(.byteCount(style: .file, spellsOutZero: false))
        let total = download.total.map { " / " + Int64($0).formatted(.byteCount(style: .file)) } ?? ""
        return VStack(spacing: 5) {
            HStack {
                Text(tr("正在下载"))
                Spacer()
                if let percent = download.percent {
                    Text("\(percent)%").foregroundStyle(accent)
                }
            }
            .font(.system(size: 12, weight: .medium))
            // The system progress indicator loses its tint in an inactive window.
            GeometryReader { bar in
                Capsule().fill(accent.opacity(0.16))
                if let percent = download.percent {
                    Capsule().fill(accent).frame(width: bar.size.width * CGFloat(percent) / 100)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { frame in
                        let phase: Double = reduceMotion ? 0.5 : (1 - cos(frame.date.timeIntervalSinceReferenceDate * 4)) / 2
                        Capsule().fill(accent).frame(width: bar.size.width / 3)
                            .offset(x: bar.size.width * 2 / 3 * CGFloat(phase))
                    }
                }
            }
            .frame(height: 6)
            .accessibilityRepresentation {
                ProgressView(tr("下载进度"), value: download.percent.map(Double.init), total: 100)
            }
            HStack(spacing: 4) {
                if let latest = updates.status?.latest { Text(latest) }
                Spacer(minLength: 0)
                Text(bytes + total)
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .monospacedDigit().frame(width: 174)
    }

    @ViewBuilder private var preview: some View {
        let fields = controller.displayMeter.visible
        if fields.isEmpty {
            HStack(spacing: 0) {
                Image(systemName: "plus").padding(.trailing, 8)
                Text(controller.desktop.text("给 Codex 发消息"))
                Spacer()
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 17))
            }
            .foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
        } else {
            ViewThatFits(in: .horizontal) {
                previewRow(fields[...], size: 12, spacing: 8)
                previewRow(fields[...], size: 10, spacing: 4)
                previewRow(fields[...], size: 10, spacing: 2)
                VStack(spacing: 0) {
                    let split = (fields.count + 1) / 2
                    previewRow(fields[..<split], size: 10, spacing: 5)
                    previewRow(fields[split...], size: 10, spacing: 5)
                }
            }
        }
    }

    private func previewRow(_ fields: ArraySlice<MeterField>, size: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(fields.indices, id: \.self) { index in
                let field = fields[index]
                let previous = fields[..<index].last
                let previousStyle = previous.flatMap { controller.meter.styles[$0.rawValue] }
                let paired = field == .context && previous == .contextTokens || field == .contextTokens && previous == .context
                if paired {
                    Text("·").foregroundStyle(.secondary).padding(.horizontal, spacing)
                } else if previous != nil {
                    Divider().frame(height: 14).padding(.horizontal, spacing)
                }
                FieldPreview(field: field, meter: controller.displayMeter, size: size,
                             sharedLabel: paired && previousStyle?.hideLabel != true && previousStyle?.text == nil)
            }
        }
        .font(.system(size: size, weight: .medium)).minimumScaleFactor(0.8).frame(minHeight: 14)
    }
}

private struct DesktopRow: View {
    @ObservedObject var controller: Controller
    @ObservedObject var connection: DesktopConnection
    let violet, accent, green: Color

    var body: some View {
        let desktop = connection.id
        let installed = controller.installedClients.contains(desktop)
        let active = installed && connection.bridge != nil && connection.enabled
        let title = controller.actionTitle(for: connection)
        let detail = controller.detail(for: connection)
        HStack(spacing: 10) {
            Toggle(desktop.name, isOn: Binding(
                get: { controller.selectedClients.contains(desktop) },
                set: { controller.selectClient(connection, enabled: $0) }
            ))
            .toggleStyle(.checkbox).labelsHidden()
            if let url = connection.url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 34, height: 34).help(url.path)
            } else {
                Image(systemName: "app.dashed").font(.system(size: 25))
                    .foregroundStyle(.secondary).frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(desktop.name).font(.system(size: 14, weight: .medium))
                HStack(spacing: 5) {
                    Circle().fill(active && connection.connectedWindows > 0 ? green :
                        (installed && (!controller.loginReady || connection.launching || active) ? .orange : .secondary))
                        .frame(width: 6, height: 6)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(detail)
                }
            }
            Spacer(minLength: 0)
            if installed {
                Button(title) { controller.performAction(connection) }
                    .buttonStyle(InstallerButton(color: active ? accent : violet, filled: !active))
                    .modifier(InstallerFocus(color: accent))
                    .frame(width: 154)
                    .accessibilityLabel(title + " · " + desktop.name)
            }
        }
        .frame(minHeight: 40)
        .disabled(controller.busy || connection.launching)
    }
}

private extension MeterField {
    var isContext: Bool { self == .context || self == .contextTokens }

    func defaultIconSize(for mark: MeterField?) -> Int {
        isContext && mark == .context ? 14 : 13
    }

    var symbol: String {
        switch self {
        case .tps: return "waveform.path.ecg"
        case .firstReplyMs: return "stopwatch"
        case .cache: return "arrow.clockwise.circle"
        case .sessionTokens: return "square.3.layers.3d"
        case .contextTokens: return "text.bubble"
        case .context: return "chart.pie"
        case .input: return "arrow.up"
        case .output: return "arrow.down"
        case .turns: return "arrow.left.arrow.right"
        case .compactions: return "arrow.down.right.and.arrow.up.left"
        }
    }
}

private extension FieldStyle {
    func mark(for field: MeterField, hidden: Set<MeterField> = []) -> MeterField? {
        if let icon { return MeterField(rawValue: icon) }
        if field == .contextTokens || field == .context && hidden.contains(.contextTokens) { return .context }
        return field == .tps || field == .input || field == .output ? field : nil
    }

    func usesArrow(for field: MeterField) -> Bool {
        (field == .input || field == .output) && mark(for: field) == field
    }

    func color(_ key: KeyPath<FieldStyle, String?>, in scheme: ColorScheme) -> Color {
        // Match the light and dark palettes in Pixel.js.
        let dark = scheme == .dark
        let fallback: Int
        switch key {
        case \.label, \.iconColor: fallback = dark ? 0xc2c5d0 : 0x606772
        case \.empty: fallback = dark ? 0xaeb1bf : 0x858a91
        case \.good: fallback = dark ? 0x65dda4 : 0x219b61
        case \.warn: fallback = dark ? 0xffca69 : 0xaf7600
        case \.bad: fallback = dark ? 0xff8589 : 0xce2e33
        default: fallback = dark ? 0xf5f5f8 : 0x20252b
        }
        let rgb = self[keyPath: key].flatMap { Int($0.dropFirst(), radix: 16) } ?? fallback
        return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    func sampleColor(for field: MeterField, in scheme: ColorScheme) -> Color {
        guard field.dynamic && !fixed else { return color(\.value, in: scheme) }
        let low = low ?? field.limits.low, high = high ?? field.limits.high
        if field == .cache {
            return color(99 < low ? \.bad : 99 < high ? \.warn : \.good, in: scheme)
        }
        return color(63 < low ? \.good : 63 <= high ? \.warn : \.bad, in: scheme)
    }
}

private struct FieldPreview: View {
    let field: MeterField
    let meter: MeterSettings
    var size: CGFloat = 12
    var sharedLabel = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let style = meter.styles[field.rawValue] ?? FieldStyle()
        let mark = style.mark(for: field, hidden: meter.hidden)
        let iconSize = CGFloat(style.iconSize ?? field.defaultIconSize(for: mark)) * size / 16
        let valueColor = style.sampleColor(for: field, in: scheme)
        let arrow = style.usesArrow(for: field)
        let label = Text(style.text ?? field.label.text).foregroundStyle(style.color(\.label, in: scheme))
        HStack(spacing: 2) {
            if field.isContext && mark == .context {
                let stroke = iconSize * 0.15
                ZStack {
                    Circle().stroke(lineWidth: stroke).opacity(0.2)
                    Circle().trim(from: 0, to: 0.63).stroke(style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .foregroundStyle(style.iconColor == nil ? valueColor : style.color(\.iconColor, in: scheme))
                .padding(stroke / 2).frame(width: iconSize, height: iconSize).accessibilityHidden(true)
            } else if let mark {
                Image(systemName: mark.symbol).resizable().scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .foregroundStyle(style.color(\.iconColor, in: scheme))
            }
            if field != .tps && !style.hideLabel && (style.text != nil || !arrow && !sharedLabel) { label }
            Text(field.label.sample).monospacedDigit().fontWeight(style.regular ? .regular : .bold)
                .foregroundStyle(valueColor).layoutPriority(1)
            if field == .tps && !style.hideLabel { label }
        }
        .font(.system(size: size, weight: .medium)).lineLimit(1)
    }
}

struct FieldChooser: View {
    @ObservedObject var controller: Controller
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var editing: MeterField?

    var body: some View {
        if let editing {
            FieldStyleEditor(controller: controller, field: editing, accent: accent) { self.editing = nil }
        } else {
            fields
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("数据栏字段")).font(.system(size: 18, weight: .semibold))
                Spacer()
                Button(tr("恢复字段")) {
                    var settings = controller.meter
                    settings.order = MeterField.allCases
                    settings.hidden = []
                    controller.meter = settings
                }
                .help(tr("恢复默认勾选和顺序，保留各字段样式"))
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text(tr("勾选要显示的字段，拖动调整顺序。最上方的字段显示在最左侧。"))
                .font(.callout).foregroundStyle(.secondary)
            List {
                ForEach(controller.meter.order, id: \.self) { field in
                    HStack(spacing: 10) {
                        Toggle(field.label.title, isOn: Binding(
                            get: { !controller.displayMeter.hidden.contains(field) },
                            set: { selected in
                                if selected { controller.meter.hidden.remove(field) }
                                else { controller.meter.hidden.insert(field) }
                            }
                        )).toggleStyle(.checkbox)
                        Spacer()
                        FieldPreview(field: field, meter: controller.displayMeter)
                        Button(tr("样式…")) { editing = field }
                            .buttonStyle(.borderless).foregroundStyle(accent)
                            .accessibilityLabel(tr("{name}样式").replacingOccurrences(of: "{name}", with: field.label.title))
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                            .accessibilityLabel(tr("拖动排序"))
                    }
                    .frame(height: 32).contentShape(Rectangle())
                    .disabled(!controller.desktop.supports(field))
                    .opacity(controller.desktop.supports(field) ? 1 : 0.5)
                }
                .onMove { source, destination in
                    controller.meter.order.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.plain).frame(height: 400)
            .clipShape(InstallerFocus.shape)
            .overlay(InstallerFocus.shape.stroke(Color.primary.opacity(0.1)))
            HStack {
                Text(tr("已选 {n} 项").replacingOccurrences(of: "{n}", with: String(controller.displayMeter.selected.count))).foregroundStyle(accent)
                if !controller.meter.showBar {
                    Text(tr("数据栏已关闭，开启后显示所选字段")).foregroundStyle(.secondary)
                } else if controller.displayMeter.selected.isEmpty {
                    Text(tr("未选择字段，仅显示 AI 娘")).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
        .padding(20).frame(width: 448)
        .background(.background)
        .onExitCommand { dismiss() }
    }
}

struct FieldStyleEditor: View {
    @ObservedObject var controller: Controller
    let field: MeterField
    let accent: Color
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var style: FieldStyle {
        get { controller.meter.styles[field.rawValue] ?? FieldStyle() }
        nonmutating set {
            var next = newValue
            next.validate(for: field)
            if next.hideLabel != style.hideLabel || next.fixed != style.fixed || next.icon != style.icon ||
                (next.usesArrow(for: field) && next.text == nil && style.text != nil) {
                closeColorPanel()
            }
            controller.meter.styles[field.rawValue] = next == FieldStyle() ? nil : next
        }
    }

    private func closeColorPanel() {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
    }

    private func colorControl(_ title: String, _ key: WritableKeyPath<FieldStyle, String?>, fallback: Color? = nil) -> some View {
        HStack(spacing: 5) {
            ColorPicker(title, selection: Binding(
                get: {
                    if let fallback, style[keyPath: key] == nil { return fallback }
                    return style.color(key, in: scheme)
                },
                set: { color in
                    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                    let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
                    style[keyPath: key] = "#" + components.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
                }
            ), supportsOpacity: false)
            let reset = tr("恢复{name}默认颜色").replacingOccurrences(of: "{name}", with: title)
            Button { style[keyPath: key] = nil } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless).disabled(style[keyPath: key] == nil)
                .help(reset).accessibilityLabel(reset)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("{name}样式").replacingOccurrences(of: "{name}", with: field.label.title)).font(.system(size: 18, weight: .semibold))
                Spacer()
                Button(tr("恢复默认")) { style = FieldStyle() }.disabled(style == FieldStyle())
                Button(tr("完成"), action: done).keyboardShortcut(.defaultAction)
            }
            HStack {
                Text(tr("预览")).foregroundStyle(.secondary)
                Spacer()
                FieldPreview(field: field, meter: controller.displayMeter, size: 16)
                Spacer()
                Text(tr("无数据")).foregroundStyle(.secondary)
                Text("—").fontWeight(style.regular ? .regular : .bold).foregroundStyle(style.color(\.empty, in: scheme))
            }
            .padding(.horizontal, 14).frame(height: 54)
            .background(Color(nsColor: .controlBackgroundColor), in: InstallerFocus.shape)
            .overlay(InstallerFocus.shape.stroke(accent.opacity(0.3)))

            HStack {
                Text(tr("图标")).frame(width: 86, alignment: .leading)
                Picker(tr("图标"), selection: Binding(get: { style.icon ?? "" }, set: { style.icon = $0.isEmpty ? nil : $0 })) {
                    Text(tr("自动")).tag("")
                    Text(tr("隐藏")).tag("none")
                    Divider()
                    ForEach(MeterField.allCases, id: \.self) { mark in
                        if field.isContext && mark == .context {
                            Label(tr("上下文进度环"), systemImage: "circle.dashed").tag(mark.rawValue)
                        } else {
                            Label(mark.label.title, systemImage: mark.symbol).tag(mark.rawValue)
                        }
                    }
                }
                .labelsHidden().frame(width: 148, alignment: .leading)
            }
            let mark = style.mark(for: field, hidden: controller.displayMeter.hidden)
            HStack {
                Text(tr("图标大小")).lineLimit(1).minimumScaleFactor(0.8).frame(width: 86, alignment: .leading)
                Picker(tr("图标大小"), selection: Binding(get: { style.iconSize ?? 0 }, set: { style.iconSize = $0 == 0 ? nil : $0 })) {
                    Text(mark == nil ? tr("自动") : tr("自动") + " · \(field.defaultIconSize(for: mark)) px").tag(0)
                    Divider()
                    ForEach(FieldStyle.iconSizes, id: \.self) { size in
                        Text("\(size) px").tag(size)
                    }
                }
                .labelsHidden().frame(width: 148, alignment: .leading)
                Spacer()
                let ringColor = field.isContext && mark == .context ? style.sampleColor(for: field, in: scheme) : nil
                colorControl(tr("图标颜色"), \.iconColor, fallback: ringColor)
            }
            .disabled(mark == nil)
            HStack {
                Toggle(tr("显示标签"), isOn: Binding(get: { !style.hideLabel }, set: { style.hideLabel = !$0 }))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 86, alignment: .leading)
                let arrow = style.usesArrow(for: field)
                TextField(arrow ? tr("留空仅显示箭头") : tr("自动") + " · \(field.label.text)", text: Binding(
                    get: { style.text ?? "" }, set: { style.text = $0 }
                ))
                .textFieldStyle(.roundedBorder).frame(width: 148).disabled(style.hideLabel)
                .accessibilityLabel(tr("短标签，最多 4 个字")).help(tr("最多 4 个字，留空使用默认标签"))
                Spacer()
                colorControl(tr("标签颜色"), \.label).disabled(style.hideLabel || arrow && style.text == nil)
            }
            HStack {
                Toggle(tr("数值加粗"), isOn: Binding(get: { !style.regular }, set: { style.regular = !$0 }))
                Spacer()
                colorControl(tr("无数据时"), \.empty)
            }
            Divider()
            HStack {
                Text(tr("数值颜色")).fontWeight(.medium).frame(width: 86, alignment: .leading)
                if field.dynamic {
                    Picker(tr("数值颜色"), selection: Binding(get: { style.fixed }, set: { style.fixed = $0 })) {
                        Text(tr("按区间")).tag(false)
                        Text(tr("固定")).tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 148)
                }
                Spacer()
                if !field.dynamic || style.fixed {
                    colorControl(tr("固定颜色"), \.value)
                }
            }
            if field.dynamic && !style.fixed { ranges }
        }
        .padding(20).frame(width: 448)
        .background(.background)
        .onDisappear(perform: closeColorPanel)
        .onExitCommand(perform: done)
    }

    private var ranges: some View {
        let low = style.low ?? field.limits.low, high = style.high ?? field.limits.high
        let cache = field == .cache
        return VStack(spacing: 14) {
            HStack {
                Text(cache ? tr("按缓存命中率") : tr("按上下文占用率")).foregroundStyle(.secondary)
                Spacer()
                Stepper(tr("下限") + " \(low)%", value: Binding(
                    get: { low }, set: { style.low = $0 == field.limits.low ? nil : $0 }
                ), in: 1...(high - 1))
                Stepper(tr("上限") + " \(high)%", value: Binding(
                    get: { high }, set: { style.high = $0 == field.limits.high ? nil : $0 }
                ), in: (low + 1)...99)
            }
            HStack {
                colorControl("< \(low)%", cache ? \.bad : \.good)
                Spacer()
                colorControl(cache ? "\(low)% – < \(high)%" : "\(low)% – \(high)%", \.warn)
                Spacer()
                colorControl(cache ? "≥ \(high)%" : "> \(high)%", cache ? \.good : \.bad)
            }
        }
        .monospacedDigit()
    }
}

private struct CompanionIcon: View {
    private static let image = Bundle.main.url(forResource: "DeepSeek", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: 28, height: 28).accessibilityHidden(true)
        }
    }
}

private struct DroolRegions: Shape {
    let group: CompanionGroup
    let mask: Int

    func path(in rect: CGRect) -> Path {
        let members: [Int], edges: [CGFloat]
        switch group {
        case .classic:
            members = [0, 5, 1, 2, 3]
            edges = [0, 270, 466, 637, 827, 1086]
        case .global:
            members = [0, 1, 2, 3]
            edges = [0, 255, 415, 597, 828]
        case .china:
            members = Array(4...10)
            edges = [0, 245, 400, 529, 669, 811, 960, 1164]
        case .all:
            return Path() // Rendered as separate global and china strips.
        }
        let scale = rect.width / edges[members.count]
        var path = Path()
        for (index, bit) in members.enumerated() where mask & (1 << bit) != 0 {
            path.addRect(CGRect(x: rect.minX + edges[index] * scale, y: rect.minY,
                                width: (edges[index + 1] - edges[index]) * scale, height: rect.height))
        }
        return path
    }
}

private struct CompanionPreview: View {
    let group: CompanionGroup
    let style: DoubaoStyle
    let droolMask: Int
    let companions: [String: NSImage]
    let scale: Int
    let maxWidth: CGFloat

    var body: some View {
        let groups: [CompanionGroup] = group == .all ? [.global, .china] : [group]
        let images = groups.compactMap { strip in
            companions[strip.variant(style)].map { (group: strip, image: $0) }
        }
        let ratio = images.reduce(CGFloat.zero) { $0 + $1.image.size.width / $1.image.size.height }
        // Reserve room for the largest setting, even for the combined strip.
        let factor = CGFloat(scale) / CGFloat(companionScales.upperBound)
        let height = min(group == .classic ? 86 : 58, maxWidth / ratio) * factor
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(images, id: \.group) { strip, image in
                Image(nsImage: image).resizable()
                    .frame(width: height * image.size.width / image.size.height, height: height)
                    .overlay {
                        if droolMask != 0, let drool = companions[strip.variant(style) + "Drool"] {
                            Image(nsImage: drool).resizable()
                                .mask(DroolRegions(group: strip, mask: droolMask))
                        }
                    }
            }
        }
        .frame(height: min(58 * factor, height)).clipped()
    }
}

private struct CompanionChooser: View {
    @ObservedObject var controller: Controller
    let companions: [String: NSImage]
    let accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4)
        let liveNames = companionNames + [DoubaoStyle.seed.title]
        // Fit whole preview rows above the two grids. Each row includes 10 pt of spacing.
        let room = max(86, (NSScreen.main?.visibleFrame.height ?? 720) - 464)
        let rows = min(CompanionGroup.allCases.count, Int(room / 74))
        let rowHeight = min(86, (room / CGFloat(rows)).rounded(.down))
        VStack(spacing: 10) {
            HStack {
                CompanionIcon()
                Text(tr("AI 娘选择")).font(.system(size: 18, weight: .semibold))
                Spacer()
                Toggle("Live2D", isOn: $controller.live2D)
                    .toggleStyle(.switch).controlSize(.small)
                    .padding(.trailing, 8)
                Button(tr("完成")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.bottom, 5)

            ScrollViewReader { reader in
                ScrollView {
                    groupButtons(height: rowHeight - 10).padding(2)
                }
                .onAppear { reader.scrollTo(controller.companionGroup) }
            }
            .frame(height: rowHeight * CGFloat(rows) - 6)

            HStack {
                Text(tr("AI 娘大小")).font(.system(size: 13, weight: .medium))
                Slider(value: Binding(
                    get: { Double(controller.companionScale) },
                    set: { controller.companionScale = Int($0.rounded()) }
                ), in: Double(companionScales.lowerBound)...Double(companionScales.upperBound), step: 5)
                .accessibilityLabel(tr("AI 娘大小"))
                .accessibilityValue("\(controller.companionScale)%")
                .tint(accent)
                Text("\(controller.companionScale)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                Button(tr("恢复默认")) { controller.companionScale = 100 }
                    .disabled(controller.companionScale == 100)
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("豆包形象")).font(.system(size: 13, weight: .medium))
                    Text(tr("用于国模组和全员")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker(tr("豆包形象"), selection: $controller.doubaoStyle) {
                    Text(DoubaoStyle.doujie.title).tag(DoubaoStyle.doujie)
                    Text(DoubaoStyle.seed.title).tag(DoubaoStyle.seed)
                }
                .labelsHidden().pickerStyle(.segmented)
            }
            .padding(.top, 5)

            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("角色动画")).font(.system(size: 13, weight: .medium))
                    Text(controller.live2D ? tr("未勾选的角色显示静态原画") : "Live2D · " + tr("已关闭"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("全选")) { controller.liveDisabledMask = 0 }
                    .disabled(!controller.live2D || controller.liveDisabledMask == 0)
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(liveNames.indices, id: \.self) { index in
                    let bit = 1 << index
                    let name = index == 8 ? DoubaoStyle.doujie.title : liveNames[index]
                    Toggle(name, isOn: Binding(
                        get: { controller.liveDisabledMask & bit == 0 },
                        set: { selected in
                            if selected { controller.liveDisabledMask &= ~bit }
                            else { controller.liveDisabledMask |= bit }
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Live2D · " + name)
                }
            }
            .disabled(!controller.live2D)

            Divider()
            HStack {
                Text(tr("流口水（可多选）")).font(.system(size: 13, weight: .medium))
                Spacer()
                Button(tr("恢复原画")) { controller.droolMask = 0 }
                    .disabled(controller.droolMask == 0)
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(companionNames.indices, id: \.self) { index in
                    let bit = 1 << index
                    Toggle(companionNames[index], isOn: Binding(
                        get: { controller.droolMask & bit != 0 },
                        set: { selected in
                            if selected { controller.droolMask |= bit }
                            else { controller.droolMask &= ~bit }
                        }
                    )).toggleStyle(.checkbox)
                }
            }
        }
        .padding(20).frame(width: 460)
        .background(.background)
        .onExitCommand { dismiss() }
    }

    private func groupButtons(height: CGFloat) -> some View {
        VStack(spacing: 10) {
            ForEach(CompanionGroup.allCases, id: \.self) { group in
                let selected = group == controller.companionGroup
                Button { controller.companionGroup = group } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16)).foregroundStyle(selected ? accent : Color.secondary.opacity(0.5))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.label.title).font(.system(size: 14, weight: .semibold))
                            Text(tr("{n} 人").replacingOccurrences(of: "{n}", with: String(group.label.count))).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: 60, alignment: .leading)
                        CompanionPreview(group: group, style: controller.doubaoStyle,
                                         droolMask: controller.droolMask, companions: companions,
                                         scale: controller.companionScale, maxWidth: 272)
                            .frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14).frame(height: height)
                    .background(selected ? accent.opacity(0.1) : Color(nsColor: .controlBackgroundColor), in: InstallerFocus.shape)
                    .overlay(InstallerFocus.shape.stroke(selected ? accent : Color.primary.opacity(0.1), lineWidth: selected ? 1.5 : 1))
                }
                .buttonStyle(.plain)
                .modifier(InstallerFocus(color: accent))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(group)
            }
        }
    }
}

private struct InstallerButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    let color: Color
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(filled ? Color.white : color)
            .background(color.opacity(filled ? 1 : 0.09), in: InstallerFocus.shape)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

private struct InstallerFocus: ViewModifier {
    static let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    let color: Color

    func body(content: Content) -> some View {
        let button = content.focused($focused)
            .contentShape([.interaction, .focusEffect], Self.shape)
        if #available(macOS 14, *) {
            button.focusEffectDisabled().overlay {
                if focused && enabled {
                    Self.shape.inset(by: -1).stroke(color.opacity(0.24), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        } else {
            button
        }
    }
}
