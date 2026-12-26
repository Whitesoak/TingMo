import SwiftUI

extension Color {
    static let ink = Color(red: 0.08, green: 0.17, blue: 0.16)
    static let pine = Color(red: 0.015, green: 0.44, blue: 0.36)
    static let seafoam = Color(red: 0.45, green: 0.96, blue: 0.78)
    static let coral = Color(red: 0.94, green: 0.33, blue: 0.29)
    static let paper = Color(red: 0.958, green: 0.969, blue: 0.965)
    static let muted = Color(red: 0.36, green: 0.43, blue: 0.42)
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 2.6) {
            ForEach(Array([10.0, 20, 14, 24, 10].enumerated()), id: \.offset) { i, h in
                Capsule().fill(i == 3 ? Color.seafoam : .white).frame(width: 3.3, height: h)
                    .offset(y: i == 3 ? -1 : (i == 1 ? 1 : 0))
            }
        }
        .frame(width: 38, height: 38)
        .background(LinearGradient(colors: [.pine, .ink], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 12))
    }
}

struct Press: ButtonStyle {
    var fill: Color = .white
    var radius: CGFloat = 12
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(.black.opacity(0.05)))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct Waveform: View {
    let model: Controller
    var body: some View {
        let live = model.phase == .live
        let levels = model.levels
        Canvas { context, size in
            let count = levels.count
            let spacing = size.width / CGFloat(count)
            for i in 0..<count {
                let t = Double(i) / Double(count - 1)
                let locations = [0.12, 0.29, 0.49, 0.64, 0.81]
                let gains = [0.24, 0.56, 1.0, 0.39, 0.28]
                let profile = zip(locations, gains).reduce(0.0) { sum, pair in
                    sum + exp(-pow((t - pair.0) / 0.064, 2)) * pair.1
                }
                let amplitude = live ? levels[i] :
                    profile * (0.62 + 0.27 * sin(t * 109) + 0.11 * cos(t * 62))
                let h = max(2.5, min(1.0, amplitude) * size.height)
                let bar = CGRect(x: spacing * (CGFloat(i) + 0.5) - 1.3,
                                 y: (size.height - h) / 2, width: 2.6, height: h)
                let strength = live ? 0.28 + amplitude * 0.8 : 0.36 + 0.64 * sin(t * .pi)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.3),
                             with: .color(Color.seafoam.opacity(strength)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Console: View {
    @Bindable var model: Controller
    @ViewState private var preferences = false
    @ViewState private var history = false

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 17)
            monitor.padding(.bottom, 14)
            controls.padding(.bottom, 18)
            options
            footer.padding(.top, 14)
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .frame(width: 428)
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .tint(Color.pine)
        .buttonStyle(.plain)
        .preferredColorScheme(.light)
        .sheet(isPresented: $history) { TranscriptView(model: model) }
        .alert("听墨", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("知道了", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Brand()
            HStack(spacing: 10) {
                Text("听墨").font(.system(size: 22, weight: .bold))
                Spacer()
            }.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture())
            Button { model.floating.toggle() } label: {
                Label(model.floating ? "隐藏浮窗" : "字幕浮窗", systemImage: "pip")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.floating ? Color.pine : .ink)
                    .padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(Press(fill: model.floating ? .seafoam.opacity(0.24) : .white, radius: 10))
            .help("显示或隐藏浮窗  ⌘F")
            Button { preferences.toggle() } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 15, weight: .medium))
                    .frame(width: 42, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(Press(radius: 10))
            .help("字幕样式与术语设置")
            .popover(isPresented: $preferences, arrowEdge: .trailing) {
                Preferences(model: model)
            }
        }
    }

    private var monitor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color.seafoam).frame(width: 7, height: 7)
                    .shadow(color: .seafoam.opacity(0.6), radius: 4)
                Text(model.phase == .preparing ? "准备中" : model.status)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.seafoam)
                if model.recording {
                    Circle().fill(Color.coral).frame(width: 6, height: 6).padding(.leading, 5)
                    Text("记录中").font(.system(size: 12)).foregroundStyle(.white)
                }
                Spacer()
                Text(clockString(model.elapsed))
                    .font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.94))
            }
            Waveform(model: model).frame(height: 60).padding(.vertical, 6)
            Text(model.caption.isEmpty ? model.placeholder : model.caption)
                .font(.system(size: model.caption.isEmpty ? 13 : 15, weight: .medium))
                .foregroundStyle(.white.opacity(model.caption.isEmpty ? 0.70 : 1))
                .multilineTextAlignment(.center).lineLimit(2).truncationMode(.head)
                .frame(maxWidth: .infinity).frame(height: 42)
        }
        .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 12)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.06, green: 0.2, blue: 0.18),
                                        Color(red: 0.045, green: 0.122, blue: 0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.pine.opacity(0.38), .clear], center: .center, startRadius: 0, endRadius: 175)
            }.clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { model.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.busy ? "stop.fill" : "play.fill").font(.system(size: 13))
                    Text(model.action)
                }.frame(maxWidth: .infinity).frame(height: 46).foregroundStyle(.white)
            }
            .buttonStyle(Press(fill: model.busy ? .ink : .pine))
            .disabled(model.phase == .finishing)
            .help("开始或结束识别  ⌘↩")
            Button { model.toggleRecord() } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.recording ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(Color.coral)
                    Text(model.recording ? "停止记录" : "开始记录")
                }.frame(maxWidth: .infinity).frame(height: 46)
            }
            .buttonStyle(Press())
            .disabled(model.phase == .preparing || model.phase == .finishing)
            .help("单独切换文字记录，空闲时将同时启动识别  ⌘R")
        }.font(.system(size: 14, weight: .semibold))
    }

    private func row<Content: View>(_ icon: String, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.pine).frame(width: 20)
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            content()
        }.frame(height: 45)
    }

    private func choice(_ text: String) -> some View {
        HStack(spacing: 7) {
            Text(text).font(.system(size: 13))
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
        }.foregroundStyle(Color.muted).contentShape(Rectangle())
    }

    private var options: some View {
        VStack(spacing: 0) {
            row(model.source.symbol, "声音来源") {
                Menu {
                    Picker("声音来源", selection: $model.source) {
                        ForEach(AudioSource.allCases, id: \.self) { item in
                            Label(item.rawValue, systemImage: item.symbol).tag(item)
                        }
                    }
                } label: { choice(model.source.rawValue) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(model.busy)
            }
            Divider().padding(.leading, 30)
            row("character.bubble", "识别语言") {
                Menu {
                    Picker("识别语言", selection: $model.language) {
                        ForEach(Language.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                } label: { choice(model.language.name) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(model.busy)
            }
            Divider().padding(.leading, 30)
            row("doc.text", "自动记录") {
                Menu {
                    Picker("记录格式", selection: $model.format) {
                        ForEach(LogFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: { choice(model.format.rawValue.uppercased()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(model.recording)
                Toggle("自动记录", isOn: $model.autoSave).toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .help("下次开始识别时自动保存文字")
            }
            Divider().padding(.leading, 30)
            row("folder", "记录目录") {
                Button { model.openFolder() } label: {
                    Text(model.folder.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Color.muted)
                }.help("在访达中打开 " + model.folder.path)
                Button("更改") { model.pickFolder() }
                    .foregroundStyle(Color.pine).fontWeight(.medium).disabled(model.recording)
            }
        }.padding(.horizontal, 16).background(.white, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(.black.opacity(0.05)))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if model.silent {
                Image(systemName: "speaker.slash")
                Text("未检测到声音，请检查输入和权限")
            } else if let url = model.lastURL {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Label(model.recording ? "查看记录文件" : "定位最近记录", systemImage: "folder")
                }.help(url.path)
            } else {
                Label("本地识别 · 不保存音频", systemImage: "lock.shield")
            }
            Spacer()
            Button { history = true } label: {
                Label("查看全文", systemImage: "text.alignleft")
                    .foregroundStyle(Color.pine)
            }.disabled(model.caption.isEmpty && model.lines.isEmpty)
        }.font(.system(size: 12)).foregroundStyle(Color.muted)
    }
}

// Use the property wrapper on Command Line Tools installations without SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>
