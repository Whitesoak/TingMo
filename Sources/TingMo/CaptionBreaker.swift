import Foundation
import NaturalLanguage

/// Boundaries are character offsets, so a hypothesis can be laid out again
/// without ever committing its provisional punctuation to the transcript.
enum CaptionBreaker {
    private static let stops: Set<Character> = Set("。！？!?；;…\n")
    private static let soft: Set<Character> = Set("，,、：:")
    private static let closing: Set<Character> = Set("”’」』）》】〕）)\"'")
    private static let opening: Set<Character> = Set("“‘「『（《【〔(")
    private static let digits: Set<Character> = Set("0123456789一二三四五六七八九十百千万亿两点〇零")
    private static let starters = [
        "接下来", "下一步", "而且", "尽管", "即使", "虽然", "否则", "与此同时", "然后", "另外", "首先", "其次", "最后", "所以", "但是", "不过",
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
        if i > 1 && ",，:：".contains(a) && s[i-2].isNumber && b.isNumber { return true }
        if i > 1 && "'’".contains(a) && latin(s[i-2]) && latin(b) { return true }
        if i+1 < s.count && "'’".contains(b) && latin(a) && latin(s[i+1]) { return true }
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

    static func ranges(_ source: String, clock: [Word] = [], pauses: [Range<Double>] = [],
                       locked: Set<Int> = [], preferred: Set<Int> = []) -> [Range<Int>] {
        let s = Array(source)
        guard !s.isEmpty else { return [] }
        let timed = clock.count == s.count
        var widths = [0.0]
        for ch in s { widths.append(widths.last! + (ch.isASCII ? 0.53 : 1.0)) }
        var boundaries = Set<Int>()
        if widths.last! > 15 || (timed && clock.last!.end - clock.first!.start > 8) {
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
                    // Space and punctuation runs often carry the pause. Score
                    // the break after them, where the next word really starts.
                    var cut = nearest
                    while cut < s.count && (s[cut].isWhitespace || soft.contains(s[cut]) || stops.contains(s[cut])) {
                        cut += 1
                    }
                    measured[cut] = max(measured[cut] ?? 0, quiet.upperBound-quiet.lowerBound)
                }
            }
        }
        // Score whole paths through a sentence. A cheap break at a comma is
        // useful only if the lines on BOTH sides can still be read comfortably.
        var candidates = [0]
        var cost = [Double](repeating: .infinity, count: s.count + 1)
        var parent = [Int](repeating: 0, count: s.count + 1)
        cost[0] = 0
        for i in 1...s.count {
            let last = i == s.count
            if !last && protected(s, at: i) { continue }
            let orphan = i+1 == s.count && s[i].isLetter && s[i-1] == "。"
            let required = last || (isEnd(s, at: i) && !orphan) || locked.contains(i)
            var penalty = 0.0
            if !required {
                let comma = soft.contains(s[i-1])
                let phrase = starters.contains { s[i...].starts(with: $0) }
                let pause = timed ? max(measured[i] ?? 0, clock[i].start - clock[i-1].end) : 0
                if preferred.contains(i) { penalty -= 4 }
                if comma { penalty -= 19 }
                if phrase { penalty -= comma ? 2 : 11 }
                if !comma && !phrase && !s[i-1].isWhitespace && !boundaries.contains(i) { penalty += 6 }
                if "的在和与从把对是将了及这那第新每".contains(s[i-1]) { penalty += 9 }
                if "的了吗呢着过们".contains(s[i]) { penalty += 12 }
                // Weak acoustic gaps are good tie breakers. Without linguistic
                // support, require real silence before splitting a short phrase.
                let support = comma || phrase
                penalty -= pause >= 0.5 ? 36 : min(support ? 22 : 13, max(0, pause - 0.10) * 80)
            }
            let limit = required && s[i-1].isPunctuation ? 24.0 : 23.0
            for j in candidates.reversed() {
                let width = widths[i] - widths[j]
                if width > limit && j != candidates.last { break }
                let duration = timed ? clock[i-1].end - clock[j].start : 0
                let delta = width - 15
                let short = max(0, 6 - width)
                let slow = max(0, duration - 8)
                let line = 19 + delta * delta * 0.08 + short * short * 3 + slow * slow * 3
                let score = cost[j] + line + penalty
                if score < cost[i] {
                    cost[i] = score
                    parent[i] = j
                }
            }
            if required { candidates.removeAll(keepingCapacity: true) }
            candidates.append(i)
        }
        var blocks: [Range<Int>] = []
        var end = s.count
        while end > 0 {
            let from = parent[end]
            if from > 0 && s[from..<end].allSatisfy({ $0.isPunctuation || $0.isWhitespace }) {
                // Fold isolated punctuation back into the preceding line.
                blocks.append(parent[from]..<end)
                end = parent[from]
            } else {
                blocks.append(from..<end)
                end = from
            }
        }
        return blocks.reversed()
    }

    static func layout(_ text: String) -> String {
        render(text, ranges: ranges(text))
    }

    static func render(_ text: String, ranges: [Range<Int>]) -> String {
        let chars = Array(text)
        return ranges.map { String(chars[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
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

// A repeated preview boundary can stay put while the tail grows. No draft
// text is ever copied to the final transcript or used to override a revision.
struct CaptionPreview {
    private var previous = ""
    private var proposed = Set<Int>()
    private var locked = Set<Int>()

    mutating func update(_ text: String) -> String {
        let shared = zip(previous, text).prefix { $0 == $1 }.count
        locked = locked.filter { $0 < shared }
        let parts = CaptionBreaker.ranges(text, locked: locked, preferred: proposed.filter { $0 + 3 <= shared })
        let next = Set(parts.dropLast().map(\.upperBound))
        locked.formUnion(next.intersection(proposed).filter { $0 + 3 <= shared })
        previous = text
        proposed = next
        return CaptionBreaker.render(text, ranges: parts)
    }
}
