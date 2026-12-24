import SwiftUI

struct Preferences: View {
    @Bindable var model: Controller
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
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
            HStack {
                Text("底色")
                Slider(value: $model.opacity, in: 0.35...1, step: 0.01)
                Text("\(Int(round(model.opacity * 100)))%").monospacedDigit().frame(width: 34)
            }
            Text("你好，听墨")
                .font(.system(size: model.fontSize, weight: .medium))
                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 58)
                .background(Color.ink.opacity(model.opacity), in: RoundedRectangle(cornerRadius: 12))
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
        .frame(width: 280).padding(20).tint(Color.pine).buttonStyle(.plain)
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
                    LazyVStack(alignment: .leading, spacing: 13) {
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

struct FloatingCaption: View {
    let model: Controller
    @ViewState private var hover = false
    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Color.seafoam)
                Text(model.busy ? model.source.rawValue : "听墨")
                    .font(.system(size: 11, weight: .medium))
                if model.recording {
                    Circle().fill(Color.coral).frame(width: 6, height: 6)
                }
                Spacer()
                HStack(spacing: 4) {
                    Button { model.showConsole?() } label: {
                        Image(systemName: "macwindow").frame(width: 26, height: 24).contentShape(Rectangle())
                    }.help("显示控制台")
                    Button { model.toggle() } label: {
                        Image(systemName: model.busy ? "stop.fill" : "play.fill")
                            .frame(width: 26, height: 24).contentShape(Rectangle())
                    }.help(model.action).disabled(model.phase == .finishing)
                    Button { model.floating = false } label: {
                        Image(systemName: "xmark").frame(width: 26, height: 24).contentShape(Rectangle())
                    }.help("隐藏字幕浮窗")
                }.opacity(hover ? 1 : 0.65)
            }
            .overlay {
                Capsule().fill(.white.opacity(hover ? 0.6 : 0.25)).frame(width: 36, height: 4)
                    .help("按住字幕或背景拖动浮窗")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            .frame(height: 16)
            Text(model.caption.isEmpty ? model.placeholder : model.caption)
                .font(.system(size: model.fontSize, weight: .medium))
                .foregroundStyle(.white).lineLimit(2).truncationMode(.head)
                .multilineTextAlignment(.center).lineSpacing(2)
                .shadow(color: .black.opacity(0.35), radius: 2)
                .frame(maxWidth: .infinity).frame(height: model.fontSize * 2.85)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
        .background(Color(red: 0.033, green: 0.084, blue: 0.079).opacity(model.opacity),
                    in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.13), lineWidth: 1))
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}
