import SwiftUI

struct InstallerView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var updates: UpdateChecker
    let icon: NSImage
    let companions: [String: NSImage]
    @State private var showingCompanions = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var green: Color { scheme == .dark ? Color(red: 0.42, green: 0.87, blue: 0.65) : Color(red: 0.08, green: 0.47, blue: 0.28) }
    private let violet = Color(red: 0.42, green: 0.31, blue: 0.82)
    private var accent: Color { scheme == .dark ? Color(red: 0.73, green: 0.65, blue: 1) : violet }

    private var selectionTitle: String {
        let group = controller.companionGroup
        let style = group.includesDoubao ? " · " + controller.doubaoStyle.title : ""
        return "\(group.label.title) · \(group.label.count) 人" + style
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
                    Text("趴趴喵 · Codex 用量栏").foregroundStyle(.secondary)
                }
                Spacer()
                if updates.available {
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
                            Text(updates.title).frame(minWidth: 48)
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
                CompanionPreview(group: controller.companionGroup, style: controller.doubaoStyle, companions: companions, maxWidth: 412)
                    .frame(height: 58, alignment: .bottom).zIndex(1)
                HStack(spacing: 0) {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(accent)
                    Text(" 46.8 ").bold() + Text("TPS").foregroundColor(.secondary)
                    Divider().padding(.horizontal, 13)
                    Text("缓存 ").foregroundColor(.secondary) + Text("99.6%").bold().foregroundColor(green)
                    Divider().padding(.horizontal, 13)
                    Text("已用 ").foregroundColor(.secondary) + Text("2.4M").bold()
                    Divider().padding(.horizontal, 13)
                    Text("上下文 ").foregroundColor(.secondary) + Text("63%").bold().foregroundColor(green)
                }
                .font(.system(size: 12)).monospacedDigit().frame(height: 14)
                .frame(maxWidth: .infinity).padding(.vertical, 11)
                .background(Color.white.opacity(scheme == .dark ? 0.07 : 0.9), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(accent.opacity(0.3)))
                .shadow(color: violet.opacity(0.09), radius: 9, y: 4)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("用量栏效果预览")
            .help("示例数据，实际用量会显示在 Codex 输入框上方")
            .padding(.top, 16).padding(.bottom, 14)

            HStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled").frame(width: 16)
                Text("主题").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("主题", selection: $controller.theme) {
                    ForEach(PawPeekTheme.allCases, id: \.self) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
                .disabled(controller.busy)
            }
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "cursorarrow").frame(width: 16)
                Text("数据弹窗").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("数据弹窗", selection: $controller.popupTrigger) {
                    Text("悬浮显示").tag(PopupTrigger.hover)
                    Text("点击显示").tag(PopupTrigger.click)
                }
                .labelsHidden().pickerStyle(.segmented)
                .disabled(controller.busy)
            }
            .padding(.bottom, 10)

            HStack(spacing: 8) {
                Image(systemName: "person.3").frame(width: 16)
                Text("AI 娘选择").font(.system(size: 13, weight: .medium))
                Spacer()
                Button { showingCompanions = true } label: {
                    HStack(spacing: 12) {
                        Text(selectionTitle).foregroundStyle(.secondary)
                        Text("预览与选择…").foregroundStyle(accent)
                    }
                }
                .disabled(controller.busy)
                .sheet(isPresented: $showingCompanions) {
                    CompanionChooser(controller: controller, companions: companions, accent: accent)
                }
            }
            .padding(.bottom, 18)

            HStack(spacing: 10) {
                if let url = controller.clientURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Codex").font(.system(size: 15, weight: .semibold))
                    Text(controller.clientURL?.path ?? "未检测到客户端")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(controller.installed ? (controller.loginReady ? green : .orange) : .secondary).frame(width: 7, height: 7)
                    Text(controller.installed ? (controller.loginReady ? "已安装" : "待授权") : "未安装")
                }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            Text(controller.detail)
                .font(.system(size: 12)).lineSpacing(3).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .padding(.top, 6).padding(.bottom, 12)

            HStack(spacing: 12) {
                if controller.installed {
                    Button("卸载", role: .destructive, action: controller.uninstall)
                        .buttonStyle(InstallerButton(color: .red, filled: false))
                        .modifier(InstallerFocus(color: .red))
                        .frame(width: 88)
                }
                Button(controller.actionTitle, action: controller.performAction)
                    .buttonStyle(InstallerButton(color: violet, filled: true))
                    .modifier(InstallerFocus(color: accent))
            }
            .disabled(controller.busy)
        }
        .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 26)
        .frame(width: 484)
        .background(LinearGradient(colors: [violet.opacity(0.055), .clear], startPoint: .top, endPoint: .bottom))
        .background(.background)
    }
}

private struct CompanionPreview: View {
    let group: CompanionGroup
    let style: DoubaoStyle
    let companions: [String: NSImage]
    let maxWidth: CGFloat

    var body: some View {
        if group == .classic, let art = companions["classic"] {
            Image(nsImage: art)
                .resizable().frame(width: 258, height: 86).frame(height: 58).clipped()
        } else {
            let groups: [CompanionGroup] = group == .all ? [.global, .china] : [group]
            let images = groups.compactMap { companions[$0.variant(style)] }
            let ratio = images.reduce(CGFloat.zero) { $0 + $1.size.width / $1.size.height }
            let height = min(58, maxWidth / ratio)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(images, id: \.self) { image in
                    Image(nsImage: image).resizable()
                        .frame(width: height * image.size.width / image.size.height, height: height)
                }
            }
        }
    }
}

private struct CompanionChooser: View {
    @ObservedObject var controller: Controller
    let companions: [String: NSImage]
    let accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("AI 娘选择").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.bottom, 5)

            ForEach(CompanionGroup.allCases, id: \.self) { group in
                let selected = group == controller.companionGroup
                Button { controller.companionGroup = group } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16)).foregroundStyle(selected ? accent : Color.secondary.opacity(0.5))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.label.title).font(.system(size: 14, weight: .semibold))
                            Text("\(group.label.count) 人").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(width: 44, alignment: .leading)
                        CompanionPreview(group: group, style: controller.doubaoStyle, companions: companions, maxWidth: 306)
                            .frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14).frame(height: 76)
                    .background(selected ? accent.opacity(0.1) : Color(nsColor: .controlBackgroundColor), in: InstallerFocus.shape)
                    .overlay(InstallerFocus.shape.stroke(selected ? accent : Color.primary.opacity(0.1), lineWidth: selected ? 1.5 : 1))
                }
                .buttonStyle(.plain)
                .modifier(InstallerFocus(color: accent))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("豆包形象").font(.system(size: 13, weight: .medium))
                    Text("用于国模组和全员").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("豆包形象", selection: $controller.doubaoStyle) {
                    Text(DoubaoStyle.doujie.title).tag(DoubaoStyle.doujie)
                    Text(DoubaoStyle.seed.title).tag(DoubaoStyle.seed)
                }
                .labelsHidden().pickerStyle(.segmented)
            }
            .padding(.top, 5)
        }
        .padding(20).frame(width: 460)
        .background(.background)
        .onExitCommand { dismiss() }
    }
}

private struct InstallerButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    let color: Color
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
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
