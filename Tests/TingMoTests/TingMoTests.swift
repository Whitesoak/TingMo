import AVFoundation
import Foundation
import Testing
@testable import TingMo

@Test func timestampRollover() {
    #expect(clockString(3599.9996, precise: true) == "01:00:00,000")
    #expect(clockString(-1) == "00:00:00")
    #expect(clockString(95.005, precise: true) == "00:01:35,005")
}

@Test func vocabulary() {
    let vocab = Vocabulary("听墨\n达魔=>达摩\n达魔院 => 达摩院\n\n听墨")
    #expect(vocab.hints == ["听墨", "达摩", "达摩院"])
    #expect(vocab.apply(" 达魔院 ，你好 。") == "达摩院，你好。")
}

@Test func recordingWindows() {
    let vocab = Vocabulary("")
    let words = ["一","二","三","四"].enumerated().map {
        Word(text: $1, start: Double($0), end: Double($0 + 1))
    }
    let line = Caption(start: 0, end: 4, text: "一二三四", words: words)
    #expect(line.clipped(from: 0, to: 1.5, using: vocab)?.text == "一")
    let second = line.clipped(from: 1.5, to: 3, using: vocab)
    #expect(second?.text == "二三")
    #expect(second?.start == 0 && second?.end == 1.5)
    #expect(line.clipped(from: 4, to: 10, using: vocab) == nil)
}

@Test func incrementalSave() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    let one = try LogFile(folder: folder, format: .srt, offset: 2, date: now)
    let two = try LogFile(folder: folder, format: .srt, offset: 2, date: now)
    #expect(one.url != two.url)
    let sample = Caption(start: 3.25, end: 4.4, text: "测试。")
    try one.append(sample, vocabulary: Vocabulary(""))
    #expect(try String(contentsOf: one.url, encoding: .utf8) == "1\n00:00:01,250 --> 00:00:02,400\n测试。\n\n")
    #expect(LogFormat.txt.render(sample, index: 1) == "[00:00:03] 测试。\n")
    try one.close()
    try two.close()
}

// Optional local integration test. No audio hardware is accessed.
@Test @MainActor func speechFixture() async throws {
    guard let path = ProcessInfo.processInfo.environment["TINGMO_WAV"] else { return }
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let recognition = try await Recognition.prepare(.chinese, vocabulary: Vocabulary("")) { print($0) }
    var finals: [Caption] = []
    var drafts = 0
    var previewBeforeEnd = false
    let feed = try await recognition.start(onText: { line, final in
        if final { finals.append(line) } else { drafts += 1 }
    }, onPreview: { text in
        if !text.isEmpty { previewBeforeEnd = true }
    }, meter: { _ in }, failure: { Issue.record("\($0)") })
    let start = ContinuousClock.now
    while file.framePosition < file.length {
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
        try file.read(into: pcm)
        feed.push(pcm)
        if ProcessInfo.processInfo.environment["TINGMO_REALTIME"] == "1" {
            try await ContinuousClock().sleep(until: start.advanced(by: .seconds(Double(file.framePosition) / pcm.format.sampleRate)))
        }
    }
    if ProcessInfo.processInfo.environment["TINGMO_REALTIME"] == "1" { #expect(previewBeforeEnd) }
    try await recognition.finish()
    let text = finals.map(\.text).joined()
    print("Drafts", drafts, "finals", finals.count, "transcript", text)
    #expect(drafts > 0)
    #expect(!text.isEmpty)
    #expect(abs(feed.seconds - Double(file.length) / file.processingFormat.sampleRate) < 0.05)
    if let expected = ProcessInfo.processInfo.environment["TINGMO_EXPECT"] { #expect(text == expected) }
}

@Test func nameCorrections() {
    let vocab = Vocabulary("达摩院")
    #expect(vocab.apply("去达魔院参观") == "去达摩院参观")
    #expect(vocab.apply("去达摩园参观") == "去达摩园参观")
    #expect(Vocabulary("达摩院\n达魔院").apply("达魔院") == "达魔院")
    #expect(Vocabulary("达摩院", mandarin: false).apply("达魔院") == "达魔院")
}

@Test func timedSegmentation() {
    let line = Caption(start: 1, end: 8, text: "第一句。第二句", words: [
        Word(text: "第一句", start: 1, end: 3), Word(text: "。", start: 3, end: 3),
        Word(text: "第二句", start: 4, end: 8)
    ])
    let parts = line.split(using: Vocabulary(""))
    #expect(parts.map(\.text) == ["第一句。", "第二句"])
    #expect(parts.map(\.start) == [1, 4])
}

@Test @MainActor func cancelBeforeFirstBuffer() async throws {
    guard ProcessInfo.processInfo.environment["TINGMO_WAV"] != nil else { return }
    let session = try await Recognition.prepare(.chinese, vocabulary: Vocabulary(""), refine: false) { _ in }
    _ = try await session.start(onText: { _, _ in Issue.record("空输入产生了文字") },
                                meter: { _ in }, failure: { _ in })
    try await session.finish()
}

@Test func changingRecordingMidSentence() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let first = try LogFile(folder: dir, format: .txt, offset: 0)
    first.until = 1.5
    let second = try LogFile(folder: dir, format: .txt, offset: 2.5)
    let input = Caption(start: 0, end: 4, text: "甲乙丙", words: [
        Word(text: "甲", start: 0, end: 1), Word(text: "乙", start: 1.5, end: 2.5),
        Word(text: "丙", start: 3, end: 4)
    ])
    for file in [first, second] {
        try file.append(input, vocabulary: Vocabulary(""))
        try file.close()
    }
    #expect(try String(contentsOf: first.url, encoding: .utf8) == "[00:00:00] 甲\n")
    #expect(try String(contentsOf: second.url, encoding: .utf8) == "[00:00:00] 丙\n")
}
