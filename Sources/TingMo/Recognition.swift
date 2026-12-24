import Speech
import AVFoundation

@MainActor
final class Recognition {
    private let analyzer: SpeechAnalyzer
    private let transcriber: SpeechTranscriber
    private let vocabulary: Vocabulary
    private var reader: Task<Void, Never>?
    private(set) var feed: AudioFeed?
    private var closing = false
    private var previewEngine: SpeechAnalyzer?
    private var previewReader: Task<Void, Never>?
    private let refine: Bool

    private init(module: SpeechTranscriber, vocabulary: Vocabulary, refine: Bool) {
        self.refine = refine
        transcriber = module
        analyzer = SpeechAnalyzer(modules: [module])
        self.vocabulary = vocabulary
    }

    static func prepare(_ language: Language, vocabulary: Vocabulary, refine: Bool = true,
                        progress: @MainActor (String) -> Void) async throws -> Recognition {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(
            equivalentTo: Locale(identifier: language.rawValue)
        ) else { throw AppError("当前设备不支持该语言的本地识别，请切换语言。") }

        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                       reportingOptions: refine ? [.volatileResults] : [.volatileResults, .fastResults],
                                       attributeOptions: [.audioTimeRange])
        try Task.checkCancellation()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            progress("正在下载\(language.name)语音模型…")
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        progress("正在加载本地模型…")
        let engine = Recognition(module: module, vocabulary: vocabulary, refine: refine)
        if !vocabulary.hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: vocabulary.hints]
            try await engine.analyzer.setContext(context)
        }
        return engine
    }

    // A fast decoder can omit words in a long utterance. Feed a second, independent
    // analysis session from the same immutable PCM and commit only its standard pass.
    private func startPreview(format: AVAudioFormat,
                              display: @escaping @MainActor (String) -> Void) async -> AsyncStream<AnalyzerInput>.Continuation? {
        guard refine, let locale = transcriber.selectedLocales.first else { return nil }
        let fast = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let engine = SpeechAnalyzer(modules: [fast])
        let (inputs, sink) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(600))
        do {
            if !vocabulary.hints.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings = [.general: vocabulary.hints]
                try await engine.setContext(context)
            }
            try await engine.prepareToAnalyze(in: format)
            try await engine.start(inputSequence: inputs)
            previewEngine = engine
            previewReader = Task { [vocabulary] in
                do {
                    for try await value in fast.results {
                        let text = vocabulary.apply(String(value.text.characters))
                        if text.contains(where: { $0.isLetter || $0.isNumber }) { display(text) }
                    }
                } catch { display("") }
            }
            return sink
        } catch {
            await engine.cancelAndFinishNow()
            return nil // Standard-pass provisional text remains available.
        }
    }

    func start(onText: @escaping @MainActor (Caption, Bool) -> Void,
               onPreview: @escaping @MainActor (String) -> Void = { _ in },
               meter: @escaping @Sendable (AudioFeed.Meter) -> Void,
               failure: @escaping @Sendable (String) -> Void) async throws -> AudioFeed {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppError("没有兼容的语音输入格式。")
        }
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        let preview = await startPreview(format: format, display: onPreview)
        let feed = AudioFeed(target: format, preview: preview, report: meter, fail: failure)
        self.feed = feed
        reader = Task { [weak self, transcriber, vocabulary] in
            do {
                for try await result in transcriber.results {
                    let text = vocabulary.apply(String(result.text.characters))
                    let from = result.range.start.seconds
                    let to = result.range.end.seconds
                    guard from.isFinite, to.isFinite, to >= from else { continue }
                    var words: [Word] = []
                    if result.isFinal {
                        for run in result.text.runs {
                            let t = run.audioTimeRange
                            let first = t?.start.seconds ?? words.last?.end ?? from
                            let last = t?.end.seconds ?? first
                            words.append(Word(text: String(result.text[run.range].characters),
                                              start: first, end: last))
                        }
                    }
                    let line = Caption(start: from, end: to, text: text, words: words)
                    if result.isFinal {
                        let pauses = feed.pauses(from: from, to: to)
                        for part in line.split(using: vocabulary, pauses: pauses) { onText(part, true) }
                    } else { onText(line, false) }
                }
                if self?.closing == false { failure("本地识别服务意外结束，请重新开始。") }
            } catch {
                if !Task.isCancelled { failure(error.localizedDescription) }
            }
        }
        try await analyzer.start(inputSequence: feed.stream)
        return feed
    }

    func finish() async throws {
        closing = true
        feed?.finish()
        if let previewEngine {
            await previewEngine.cancelAndFinishNow()
            await previewReader?.value
        }
        do {
            if let feed, feed.seconds > 0 {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            await reader?.value
            throw error
        }
        await reader?.value
    }
}
