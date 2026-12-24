import Foundation
import NaturalLanguage

/// Boundaries are character offsets, so a hypothesis can be laid out again
/// without ever committing its provisional punctuation to the transcript.
enum CaptionBreaker {
    private static let stops: Set<Character> = Set("。！？!?；;…\n")
    private static let soft: Set<Character> = Set("，,、：:")
    private static let closing: Set<Character> = Set("”’」』）》】〕)\"'")
    private static let opening: Set<Character> = Set("“‘「『（《【〔(")
    private static let digits: Set<Character> = Set("0123456789一二三四五六七八九十百千万亿两点〇零")
    private static let starters = [
        "接下来", "下一步", "然后", "另外", "首先", "其次", "最后", "所以", "但是", "不过",
        "如果", "因为", "同时", "还有", "现在", "那么", "我们", "大家", "请大家", "今天", "明天"
    ].map { Array($0) }

    private static func latin(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }

    private static func protected(_ s: [Character], at i: Int) -> Bool {
        let a = s[i-1], b = s[i]
        if opening.contains(a) || closing.contains(b) || stops.contains(b) ||
            soft.contains(b) || ".%％".contains(b) { return true }
        if latin(a) && latin(b) { return true }
        if i > 1 && ".-/:@".contains(a) && latin(s[i-2]) && latin(b) { return true }
        if i+1 < s.count && "-/@".contains(b) && latin(a) && latin(s[i+1]) { return true }
        return digits.contains(a) && (digits.contains(b) || "年月日号时分秒元次个万亿".contains(b))
    }

    private static func isEnd(_ s: [Character], at index: Int) -> Bool {
        var k = index - 1
        while k >= 0 && closing.contains(s[k]) { k -= 1 }
        guard k >= 0 else { return false }
        if stops.contains(s[k]) { return true }
        guard s[k] == "." else { return false }
        let prefix = String(s[max(k-10,0)...k])
        return prefix.range(of: #"(?i)(?:\b(?:mr|mrs|ms|dr|prof|sr|jr|vs|etc)|(?:\b[a-z]\.)+[a-z])\.$"#,
                            options: .regularExpression) == nil
    }

    static func ranges(_ source: String, clock: [Word] = [], pauses: [Range<Double>] = []) -> [Range<Int>] {
        let s = Array(source)
        guard !s.isEmpty else { return [] }
        let timed = clock.count == s.count
        var widths = [0.0]
        for ch in s { widths.append(widths.last! + (ch.isASCII ? 0.53 : 1.0)) }
        var boundaries = Set<Int>()
        if widths.last! > 22 || (timed && clock.last!.end - clock.first!.start > 8) {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = source
            tokenizer.enumerateTokens(in: source.startIndex..<source.endIndex) { range, _ in
                boundaries.insert(source.distance(from: source.startIndex, to: range.upperBound))
                return true
            }
        }
        var measured: [Int: Double] = [:]
        if timed && s.count > 1 {
            for quiet in pauses {
                // Silence often falls in the leading portion of the next word.
                let pivot = quiet.lowerBound + min(0.06, quiet.upperBound - quiet.lowerBound)
                let nearest = clock.indices.min { abs(clock[$0].start-pivot) < abs(clock[$1].start-pivot) }!
                if nearest > 0 && abs(clock[nearest].start-pivot) < 0.35 {
                    measured[nearest] = max(measured[nearest] ?? 0, quiet.upperBound-quiet.lowerBound)
                }
            }
        }
        var blocks: [Range<Int>] = []
        var from = 0
        while from < s.count {
            var cut = s.count
            var best: Int?
            var high = -Double.infinity
            for i in (from+1)..<s.count {
                if protected(s, at: i) { continue }
                if isEnd(s, at: i) { cut = i; break }
                let size = widths[i] - widths[from]
                let left = widths[s.count] - widths[i]
                let comma = soft.contains(s[i-1])
                let phrase = starters.contains { s[i...].starts(with: $0) }
                let pause = timed ? max(measured[i] ?? 0, clock[i].start - clock[i-1].end) : 0
                let gap = pause >= 0.5 || (comma && pause >= 0.23)
                if left >= 3 && ((size >= 7 && gap) || (size >= 11 && comma) || (size >= 15 && phrase)) {
                    cut = i
                    break
                }
                if size >= 4 && left >= 3 {
                    var score = min(9, pause * 32) - abs(size - 17) * 0.36
                    if comma { score += 12 }
                    if phrase { score += 9 }
                    if boundaries.contains(i) || s[i-1].isWhitespace { score += 5 }
                    if "的在和与从把对是将了及这那第新每".contains(s[i-1]) { score -= 5 }
                    if "的了吗呢着过".contains(s[i]) { score -= 8 }
                    if score > high { best = i; high = score }
                }
                let long = timed && size >= 14 && clock[i].start - clock[from].start > 8
                if let best, size >= 23 || long { cut = best; break }
            }
            if let previous = blocks.last, s[from..<cut].allSatisfy({ $0.isPunctuation || $0.isWhitespace }) {
                blocks[blocks.count-1] = previous.lowerBound..<cut
            } else {
                blocks.append(from..<cut)
            }
            from = cut
            while from < s.count && s[from].isWhitespace { from += 1 }
        }
        return blocks
    }

    static func layout(_ text: String) -> String {
        let chars = Array(text)
        return ranges(text).map { String(chars[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: "\n")
    }

    static func recent(_ committed: [Caption], draft: String) -> String {
        var rows = committed.suffix(2).map(\.text)
        let pending = draft.split(separator: "\n").map(String.init)
        if let last = rows.last, let first = pending.first {
            let previous = last.trimmingCharacters(in: .punctuationCharacters)
            if !previous.isEmpty && first.hasPrefix(previous) { rows.removeLast() }
        }
        return (rows + pending).suffix(2).joined(separator: "\n")
    }
}
