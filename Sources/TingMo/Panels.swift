import SwiftUI

struct Preferences: View {
    @Bindable var model: Controller
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("字幕设置").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }.foregroundStyle(Color.pine)
            }
            HStack {
                Text("字号")
                Slider(value: $model.fontSize, in: 16...32, step: 1)
                Text("\(Int(model.fontSize))").monospacedDigit().frame(width: 34)
            }
            GlassControls(model: model)
            ZStack {
                LinearGradient(colors: [Color(red: 0.12, green: 0.23, blue: 0.36),
                                        Color(red: 0.09, green: 0.54, blue: 0.53),
                                        Color(red: 0.89, green: 0.59, blue: 0.36)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text("你好，听墨")
                    .font(.system(size: model.fontSize, weight: .medium))
                    .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { CaptionGlass(opacity: model.opacity, frost: model.frost, radius: 17, preview: true) }
                    .padding(10)
            }
            .frame(height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
            Divider()
            Toggle("高精度定稿", isOn: $model.refine).toggleStyle(.switch).controlSize(.small)
                .disabled(model.busy).help("使用独立模型流程复核实时字幕，增加资源消耗。")
            Text("术语与纠错").font(.headline)
            Text("每行一个人名或术语，最多 100 行。\n固定纠错可写成「听莫 => 听墨」，下次识别生效。")
                .foregroundStyle(Color.muted).font(.system(size: 12)).lineSpacing(3)
            TextEditor(text: $model.terms).font(.body).scrollContentBackground(.hidden)
                .frame(height: 96).padding(7).background(Color.paper, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.ink.opacity(0.1)))
        }
        .frame(width: 292).padding(18).tint(Color.pine).buttonStyle(.plain)
            .preferredColorScheme(.light)
    }
}

struct TranscriptView: View {
    let model: Controller
    @Environment(\.dismiss) private var dismiss
    @ViewState private var copied = false
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("本次全文").font(.title3.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(model.lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(clockString(line.start)).font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.muted)
                                Text(line.text).textSelection(.enabled).lineSpacing(4)
                            }
                        }
                        Text(model.liveDraft).foregroundStyle(Color.pine).textSelection(.enabled).id("tail")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                .onAppear { proxy.scrollTo("tail", anchor: .bottom) }
                .onChange(of: model.lines.count) { proxy.scrollTo("tail", anchor: .bottom) }
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Button(copied ? "已复制" : "复制全文") {
                    model.copyText()
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
                }
                Spacer()
                Button("另存为 " + model.format.rawValue.uppercased()) { model.export() }
                    .disabled(model.busy || model.lines.isEmpty)
                    .help("结束后可另存本次全文")
            }
        }
        .buttonStyle(.bordered).padding(18).frame(width: 390, height: 400)
        .background(Color.paper).preferredColorScheme(.light)
    }
}

private struct GlassControls: View {
    @Bindable var model: Controller
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private func row(_ label: String, value: Binding<Double>) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .foregroundStyle(Color.pine).monospacedDigit()
            }
            Slider(value: value, in: 0...1, step: 0.01)
                .accessibilityLabel(label)
                .accessibilityValue("\(Int((value.wrappedValue * 100).rounded()))%")
                .disabled(reduceTransparency)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            row("背景不透明度", value: $model.opacity)
            row("磨砂程度", value: $model.frost)
            if reduceTransparency {
                Text("系统已开启“降低透明度”，浮窗使用实色背景。")
                    .font(.caption).foregroundStyle(Color.muted)
            } else {
                HStack(spacing: 8) {
                    preset("清玻璃", opacity: 0, frost: 0)
                    preset("磨砂", opacity: 0, frost: 0.75)
                    preset("实色", opacity: 1, frost: model.frost)
                }
            }
        }
    }

    private func preset(_ title: String, opacity: Double, frost: Double) -> some View {
        Button {
            model.opacity = opacity
            model.frost = frost
        } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.pine)
        .buttonStyle(Press(fill: Color.pine.opacity(0.09), radius: 10))
    }
}

/// AppKit owns the blurred desktop. Modulate the mask rather than changing
/// the transparency of the window, which would fade the subtitles too.
private struct BackdropFrost: NSViewRepresentable {
    let strength: Double
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.state = .active
        return effect
    }

    func updateNSView(_ effect: NSVisualEffectView, context: Context) {
        let size = CGSize(width: 2 * radius + 1, height: 2 * radius + 1)
        let mask = NSImage(size: size, flipped: false) { rect in
            NSColor.white.withAlphaComponent(strength).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        effect.maskImage = mask
    }
}

/// The clear glass samples its surroundings. Keep the ink, text and buttons
/// as separate layers so the zero setting leaves a visible rim and captions.
struct CaptionGlass: View {
    let opacity: Double
    let frost: Double
    var radius: CGFloat = CaptionAppearance.cornerRadius
    var preview = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shade = CaptionAppearance.shade(opacity, reduceTransparency: reduceTransparency)
        ZStack {
            if shade < 1 && frost > 0 {
                if preview {
                    shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark).opacity(frost)
                } else {
                    BackdropFrost(strength: frost, radius: radius)
                }
            }
            shape.fill(Color(red: 0.055, green: 0.069, blue: 0.083).opacity(shade))
            // Keep reflections confined to the rim. A system clear glass
            // effect still blurs the desktop even with a transparent tint.
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.83), .white.opacity(0.24),
                                                         .white.opacity(0.12), .white.opacity(0.57)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: 1.1)
                .shadow(color: .black.opacity(0.50), radius: 1, y: 0.5)
            shape.inset(by: 1.2).strokeBorder(
                LinearGradient(colors: [.white.opacity(0.25), .clear, .black.opacity(0.18)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 0.85)
        }
        .allowsHitTesting(false)
    }
}

struct FloatingCaption: View {
    @Bindable var model: Controller
    @ViewState private var hover = false

    private func control(_ action: CaptionCommand, _ icon: String, _ title: String) -> some View {
        Button { action.run(model) } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(width: CaptionCommand.width, height: CaptionCommand.height)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title).help(title)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Color.seafoam)
                Text(model.busy ? model.source.rawValue : "听墨")
                    .font(.system(size: 11, weight: .medium))
                if model.recording {
                    Circle().fill(Color.coral).frame(width: 6, height: 6)
                }
                Spacer()
                HStack(spacing: 0) {
                    control(.appearance, "circle.lefthalf.filled", "不透明度与磨砂")
                    control(.console, "macwindow", "显示控制台")
                    control(.listening, model.busy ? "stop.fill" : "play.fill", model.action)
                        .disabled(model.phase == .finishing)
                    control(.hide, "xmark", "隐藏字幕浮窗")
                }.opacity(hover ? 1 : 0.91)
            }
            .overlay {
                Capsule().fill(.white.opacity(hover ? 0.75 : 0.42)).frame(width: 54, height: 5)
                    .help("按住字幕或背景拖动浮窗")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.94))
            .shadow(color: .black.opacity(0.55), radius: 1.5, y: 0.5)
            .frame(height: CaptionCommand.height)
            .padding(.leading, 21).padding(.trailing, CaptionCommand.right)
            .padding(.top, CaptionCommand.top)
            Text(model.caption.isEmpty ? model.placeholder : model.caption)
                .font(.system(size: model.fontSize, weight: .medium))
                .foregroundStyle(.white).lineLimit(2).truncationMode(.head)
                .multilineTextAlignment(.center).lineSpacing(2)
                .shadow(color: .black.opacity(0.70), radius: 2.5, y: 1)
                .shadow(color: .black.opacity(0.50), radius: 0.75)
                .frame(maxWidth: .infinity).frame(height: ceil(model.fontSize * 2.85)).padding(.horizontal, 20)
        }
        .padding(.bottom, 10)
        .background { CaptionGlass(opacity: model.opacity, frost: model.frost) }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .popover(isPresented: $model.showGlassControls, arrowEdge: .bottom) {
            GlassControls(model: model).frame(width: 232).padding(16)
                .foregroundStyle(Color.ink).tint(Color.pine).preferredColorScheme(.light)
        }
    }
}
