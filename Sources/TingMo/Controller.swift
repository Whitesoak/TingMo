import AppKit
import Observation
import UniformTypeIdentifiers

/// The slider controls the shade over the glass. Never fade the window itself.
enum CaptionAppearance {
    static let cornerRadius: CGFloat = 30

    static func normalized(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    static func shade(_ value: Double, reduceTransparency: Bool) -> Double {
        if reduceTransparency { return 1 }
        return normalized(value)
    }
}

@MainActor @Observable
final class Controller {
    enum Phase { case idle, preparing, live, finishing }
    private(set) var phase: Phase = .idle
    var source = AudioSource(rawValue: UserDefaults.standard.string(forKey: "source") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "source") }
    }
    var language = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .chinese {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }
    var refine = UserDefaults.standard.object(forKey: "refine") as? Bool ?? true {
        didSet { UserDefaults.standard.set(refine, forKey: "refine") }
    }
    var autoSave = UserDefaults.standard.object(forKey: "autoSave") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSave, forKey: "autoSave") }
    }
    var format = LogFormat(rawValue: UserDefaults.standard.string(forKey: "format") ?? "") ?? .txt {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "format") }
    }
    var terms = UserDefaults.standard.string(forKey: "terms") ?? "" {
        didSet { UserDefaults.standard.set(terms, forKey: "terms") }
    }
    var fontSize = UserDefaults.standard.object(forKey: "size") as? Double ?? 23 {
        didSet { UserDefaults.standard.set(fontSize, forKey: "size") }
    }
    var opacity = CaptionAppearance.normalized(UserDefaults.standard.double(forKey: "opacity")) {
        didSet { UserDefaults.standard.set(opacity, forKey: "opacity") }
    }
    var frost = CaptionAppearance.normalized(UserDefaults.standard.double(forKey: "frost")) {
        didSet { UserDefaults.standard.set(frost, forKey: "frost") }
    }
    var showGlassControls = false
    var folder = UserDefaults.standard.url(forKey: "folder")
        ?? URL.documentsDirectory.appendingPathComponent("听墨记录", isDirectory: true) {
        didSet { UserDefaults.standard.set(folder, forKey: "folder") }
    }

    var error: String?
    private(set) var status = "准备就绪"
    private(set) var elapsed = 0.0
    private(set) var levels = Array(repeating: 0.0, count: 76)
    private(set) var draft = ""
    private(set) var lines: [Caption] = []
    private(set) var recording = false
    private(set) var lastURL: URL?
    private(set) var silent = false
    var floating = false { didSet { onPanel?(floating) } }
    var onPanel: ((Bool) -> Void)?
    var showConsole: (() -> Void)?
    var changed: (() -> Void)?
    private var startup: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var token = UUID()
    private var recognition: Recognition?
    private var capture: AudioCapture?
    private var logs: [LogFile] = []
    private var vocabulary = Vocabulary("")
    private var preview = ""
    @ObservationIgnored private var fastLayout = CaptionPreview()
    @ObservationIgnored private var standardLayout = CaptionPreview()
    private var lastSound = 0.0

    var busy: Bool { phase != .idle }
    var liveDraft: String { draft.isEmpty && phase == .live ? preview : draft }
    var caption: String {
        if phase == .preparing { return "" }
        let current = phase == .live && !preview.isEmpty ? preview : draft
        return CaptionBreaker.recent(lines, draft: current)
    }
    var placeholder: String {
        switch phase {
        case .preparing: status
        case .live:
            if silent { "未检测到声音，请检查设备和权限" }
            else if lastSound > 0 { "正在识别…" }
            else { source == .mic ? "正在听，请说话…" : "等待电脑播放语音…" }
        case .finishing: "正在整理最后一句…"
        case .idle: "实时字幕将在这里显示"
        }
    }
    var action: String {
        switch phase {
        case .idle: "开始识别"
        case .preparing: "取消"
        case .live: "结束识别"
        case .finishing: "正在结束"
        }
    }

    func toggle() {
        if busy { stop() } else { start(record: autoSave) }
    }

    func toggleRecord() {
        if phase == .idle { start(record: true); return }
        guard phase == .live else { return }
        let time = recognition?.feed?.seconds ?? elapsed
        if recording {
            logs.last?.until = time
            recording = false
        } else { beginLog(at: time) }
        changed?()
    }

    private func beginLog(at time: Double) {
        do {
            let file = try LogFile(folder: folder, format: format, offset: time)
            logs.append(file)
            lastURL = file.url
            recording = true
        } catch { report("无法开始记录，请更换目录。\n" + error.localizedDescription) }
    }

    private func receive(_ item: Caption, final: Bool) {
        draft = final ? "" : standardLayout.update(item.text)
        guard final else { return }
        standardLayout = CaptionPreview()
        if lastSound <= item.end + 0.45 {
            preview = ""
            fastLayout = CaptionPreview()
        }
        if !item.text.isEmpty {
            lines.append(Caption(start: item.start, end: item.end, text: item.text))
        }
        logs.removeAll { log in
            do {
                try log.append(item, vocabulary: vocabulary)
                if log.until <= item.end { try log.close(); return true }
                return false
            } catch {
                if log.until.isInfinite { recording = false }
                report("写入失败，请在全文窗口另存。\n" + error.localizedDescription)
                return true
            }
        }
        changed?()
    }

    private func start(record: Bool) {
        guard !busy else { return }
        fastLayout = CaptionPreview()
        standardLayout = CaptionPreview()
        phase = .preparing
        status = "正在准备…"
        error = nil
        changed?()
        let key = UUID()
        token = key
        let vocab = Vocabulary(terms, mandarin: language == .chinese || language == .taiwan)
        startup = Task { [self] in
            do {
                let engine = try await Recognition.prepare(language, vocabulary: vocab, refine: refine) { [weak self] message in
                    if self?.token == key { self?.status = message }
                }
                try Task.checkCancellation()
                recognition = engine
                let feed = try await engine.start(onText: { [weak self] line, final in
                    guard let self, self.token == key else { return }
                    self.receive(line, final: final)
                }, onPreview: { [weak self] text in
                    guard let self, self.token == key else { return }
                    self.preview = self.fastLayout.update(text)
                }, meter: { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.token == key, self.phase == .live else { return }
                        self.elapsed = value.seconds
                        self.levels.removeFirst()
                        self.levels.append(value.level)
                        if value.level > 0.06 { self.lastSound = value.seconds }
                        self.silent = value.seconds - self.lastSound > 10
                    }
                }, failure: { [weak self] message in
                    Task { @MainActor in
                        guard let self, self.token == key, self.phase == .live else { return }
                        self.report(message)
                        self.stop()
                    }
                })
                try Task.checkCancellation()
                let audio: AudioCapture
                #if DEBUG
                if let path = ProcessInfo.processInfo.environment["TINGMO_DEMO"] {
                    let replay = FileReplay(path: path)
                    replay.ended = { [weak self] in self?.stop() }
                    audio = replay
                } else { audio = makeCapture() }
                #else
                audio = makeCapture()
                #endif
                capture = audio
                status = "正在接入" + source.rawValue + "…"
                try await audio.start(feed)
                try Task.checkCancellation()
                vocabulary = vocab
                preview = ""
                lines.removeAll()
                draft = ""
                elapsed = 0
                lastSound = 0
                silent = false
                levels = Array(repeating: 0.0, count: 76)
                lastURL = nil
                phase = .live
                status = "识别中"
                if record { beginLog(at: 0) }
                floating = true
                changed?()
                checkInput(key)
            } catch {
                if !Task.isCancelled { report(error.localizedDescription) }
                await finish()
            }
        }
    }

    private func makeCapture() -> AudioCapture {
        if source == .system { return SystemPlayback() }
        let mic = Microphone()
        mic.onDisconnect = { [weak self] in
            self?.report("声音输入设备已变更，请检查麦克风后重新开始。")
            self?.stop()
        }
        return mic
    }

    private func checkInput(_ key: UUID) {
        monitor = Task { [weak self] in
            var previous = -1.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard let self, self.phase == .live, self.token == key, !Task.isCancelled else { return }
                if self.elapsed == previous {
                    self.report("没有收到音频数据，请检查声音设备和录音权限后重试。")
                    self.stop()
                    return
                }
                previous = self.elapsed
            }
        }
    }

    func stop() {
        switch phase {
        case .idle, .finishing: return
        case .preparing:
            phase = .finishing
            status = "正在取消"
            startup?.cancel()
        case .live:
            phase = .finishing
            status = "正在定稿"
            Task { await finish() }
        }
        changed?()
    }

    private func finish() async {
        monitor?.cancel()
        capture?.stop()
        capture = nil
        do { try await recognition?.finish() }
        catch { if !Task.isCancelled { report("最后一句未能定稿。\n" + error.localizedDescription) } }
        token = UUID()
        recognition = nil
        preview = ""
        for log in logs {
            do { try log.close() } catch { report(error.localizedDescription) }
        }
        logs.removeAll()
        recording = false
        silent = false
        phase = .idle
        status = elapsed > 0 ? "识别已结束" : "准备就绪"
        floating = false
        startup = nil
        changed?()
    }

    private func report(_ message: String) {
        error = message
        showConsole?()
    }

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择文件夹"
        panel.directoryURL = folder
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }

    func openFolder() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch { report(error.localizedDescription) }
    }

    func copyText() {
        let body = (lines.map(\.text) + [liveDraft]).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !body.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(body, forType: .string)
    }

    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "听墨全文." + format.rawValue
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let body = lines.enumerated().map { format.render($1, index: $0 + 1) }.joined()
        do { try body.write(to: url, atomically: true, encoding: .utf8) }
        catch { report(error.localizedDescription) }
    }
}
