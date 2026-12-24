import Foundation

enum AudioSource: String, CaseIterable {
    case system = "系统声音"
    case mic = "麦克风"
    var symbol: String { self == .mic ? "mic" : "speaker.wave.2" }
}

enum Language: String, CaseIterable {
    case chinese = "zh-CN", cantonese = "zh-HK", taiwan = "zh-TW"
    case english = "en-US", japanese = "ja-JP", korean = "ko-KR"
    case french = "fr-FR", german = "de-DE", spanish = "es-ES"
    var name: String {
        switch self {
        case .chinese: "普通话（简体）"
        case .cantonese: "粤语（香港）"
        case .taiwan: "国语（繁体）"
        case .english: "英语（美国）"
        case .japanese: "日语"
        case .korean: "韩语"
        case .french: "法语"
        case .german: "德语"
        case .spanish: "西班牙语"
        }
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Vocabulary {
    private(set) var hints: [String] = []
    private var replacements: [(String, String)] = []

    private var names: [(characters: [Character], pinyin: String)] = []

    init(_ raw: String, mandarin: Bool = true) {
        for line in raw.split(whereSeparator: \.isNewline).prefix(100) {
            let pair = line.components(separatedBy: "=>").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let hint = pair.last, !hint.isEmpty, hint.count <= 80 else { continue }
            if pair.count == 2, !pair[0].isEmpty, pair[0] != hint {
                replacements.append((pair[0], hint))
            }
            guard !hints.contains(hint) else { continue }
            hints.append(hint)
            if mandarin, pair.count == 1, (3...12).contains(hint.count),
               hint.unicodeScalars.allSatisfy({ (0x4e00...0x9fff).contains($0.value) }),
               let sound = hint.applyingTransform(.mandarinToLatin, reverse: false) {
                names.append((Array(hint), sound))
            }
        }
        // Homophones with multiple user-supplied spellings are ambiguous.
        let distinct = Dictionary(grouping: names, by: { $0.pinyin })
        names.removeAll { distinct[$0.pinyin]?.count != 1 }
        names.sort { $0.characters.count > $1.characters.count }
        replacements.sort { $0.0.count > $1.0.count }
    }

    // Only substitute a single differing character when the whole Mandarin term
    // has the exact same pronunciation, including tones.
    private func correctNames(_ raw: String) -> String {
        var chars = Array(raw)
        var i = 0
        while i < chars.count {
            var advance = 1
            for name in names where i + name.characters.count <= chars.count {
                let range = i..<(i + name.characters.count)
                var different = 0
                for j in name.characters.indices where chars[i + j] != name.characters[j] {
                    different += 1
                    if different > 1 { break }
                }
                if different == 0 { advance = name.characters.count; break }
                guard different == 1,
                      String(chars[range]).applyingTransform(.mandarinToLatin, reverse: false) == name.pinyin
                else { continue }
                chars.replaceSubrange(range, with: name.characters)
                advance = name.characters.count
                break
            }
            i += advance
        }
        return String(chars)
    }

    func apply(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !names.isEmpty { text = correctNames(text) }
        for (before, after) in replacements {
            text = text.replacingOccurrences(of: before, with: after)
        }
        // Some Chinese models leave spaces before punctuation.
        for mark in "，。？！；：、" {
            text = text.replacingOccurrences(of: " " + String(mark), with: String(mark))
        }
        return text
    }
}

struct Word: Sendable {
    let text: String
    let start: Double
    let end: Double
}

struct Caption: Sendable, Identifiable {
    let id = UUID()
    let start: Double
    let end: Double
    let text: String
    var words: [Word] = []

    /// Preserve source timings across display and log splits. A single recognizer
    /// run may contain a whole phrase, including punctuation.
    func split(using vocabulary: Vocabulary, pauses: [Range<Double>] = []) -> [Caption] {
        let runs = words.isEmpty ? [Word(text: text, start: start, end: end)] : words
        let source = runs.map(\.text).joined()
        let count = max(1, source.count)
        let usable = runs.contains { $0.end > $0.start }
        var chars: [Word] = []
        for run in runs {
            let n = Double(max(1, run.text.count))
            for (j, ch) in run.text.enumerated() {
                let step = usable ? (run.end-run.start) / n : (end-start) / Double(count)
                let a = usable ? run.start + step * Double(j) : start + step * Double(chars.count)
                chars.append(Word(text: String(ch), start: a, end: a + step))
            }
        }
        let ranges = CaptionBreaker.ranges(source, clock: chars, pauses: pauses)
        guard ranges.count > 1 else { return [self] }
        var result: [Caption] = []
        for range in ranges {
            let chunk = Array(chars[range])
            let body = vocabulary.apply(chunk.map(\.text).joined())
            guard !body.isEmpty else { continue }
            let a = max(result.last?.end ?? start, chunk.first!.start)
            let b = min(end, chunk.last!.end)
            if b <= a, let previous = result.popLast() {
                result.append(Caption(start: previous.start, end: previous.end,
                                      text: previous.text + body, words: previous.words + chunk))
            } else {
                result.append(Caption(start: a, end: max(a+0.001, b), text: body, words: chunk))
            }
        }
        return result.isEmpty ? [self] : result
    }

    // Recognition often finalizes a sentence seconds after the record button was pressed.
    // Assign words to half-open recording windows by their audio timestamps.
    func clipped(from lower: Double, to upper: Double, using vocabulary: Vocabulary) -> Caption? {
        guard upper > lower, end > lower, start < upper else { return nil }
        let partial = start < lower || end > upper
        var content = text
        var first = max(start, lower)
        var last = min(end, upper)
        if partial && !words.isEmpty {
            let kept = words.filter { (lower..<upper).contains(($0.start + $0.end) / 2) }
            guard let head = kept.first, let tail = kept.last else { return nil }
            content = vocabulary.apply(kept.map(\.text).joined())
            first = max(lower, head.start)
            last = min(upper, tail.end)
        } else if partial && !(lower..<upper).contains((start + end) / 2) {
            return nil
        }
        guard !content.isEmpty else { return nil }
        return Caption(start: first - lower, end: last - lower, text: content)
    }
}

enum LogFormat: String, CaseIterable {
    case txt, srt
    var title: String { self == .txt ? "文本  TXT" : "字幕  SRT" }

    func render(_ line: Caption, index: Int) -> String {
        switch self {
        case .txt: return "[\(clockString(line.start))] \(line.text)\n"
        case .srt:
            let end = max(line.start + 0.001, line.end)
            return "\(index)\n\(clockString(line.start, precise: true)) --> \(clockString(end, precise: true))\n\(line.text)\n\n"
        }
    }
}

func clockString(_ time: Double, precise: Bool = false) -> String {
    let ms = Int((max(0, time) * 1000).rounded())
    let s = ms / 1000
    return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        + (precise ? String(format: ",%03d", ms % 1000) : "")
}

/// A file is created exclusively, even if recording is toggled twice in one second.
final class LogFile {
    let url: URL
    let format: LogFormat
    let offset: Double
    var until = Double.infinity
    private let file: FileHandle
    private var index = 0

    init(folder: URL, format: LogFormat, offset: Double, date: Date = Date()) throws {
        self.format = format
        self.offset = offset
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let prefix = "听墨 " + formatter.string(from: date)
        for n in 1...1000 {
            let name = n == 1 ? prefix : "\(prefix) (\(n))"
            let target = folder.appendingPathComponent(name).appendingPathExtension(format.rawValue)
            let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            if fd >= 0 {
                url = target
                file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                return
            }
            let code = errno
            if code != EEXIST { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        }
        throw AppError("同名文件过多，请更换记录目录。")
    }

    func append(_ caption: Caption, vocabulary: Vocabulary) throws {
        guard let part = caption.clipped(from: offset, to: until, using: vocabulary) else { return }
        let bytes = Data(format.render(part, index: index + 1).utf8)
        try file.write(contentsOf: bytes)
        index += 1
    }

    func close() throws {
        try file.synchronize()
        try file.close()
    }
}
