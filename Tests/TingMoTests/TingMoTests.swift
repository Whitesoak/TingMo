import AVFoundation
import Foundation
import Testing
import SwiftUI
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
    print("Drafts", drafts, "finals", finals.count, "lines", finals.map(\.text).joined(separator: " | "))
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

@Test func sentencesAndQuotes() {
    let raw = "他说：“开始吧！”我们先确认版本 3.14。还有问题吗？"
    #expect(CaptionBreaker.layout(raw) == "他说：“开始吧！”\n我们先确认版本 3.14。\n还有问题吗？")
    #expect(CaptionBreaker.layout("Dr. Wang is here. Let's start!") == "Dr. Wang is here.\nLet's start!")
    #expect(CaptionBreaker.layout("九点半发布v1.2.0，记得检查。") == "九点半发布v1.2.0，记得检查。")
}

@Test func previewAndFinalUseSameBreaks() {
    let raw = "我们已经完成本次产品全部功能的测试然后我们一起确认下周的具体发布日期"
    let caption = Caption(start: 10, end: 19, text: raw, words: [Word(text: raw, start: 10, end: 19)])
    let items = caption.split(using: Vocabulary(""))
    #expect(items.count == 2)
    #expect(items.last?.text.hasPrefix("然后") == true)
    #expect(items.map(\.text).joined() == raw)
    #expect(items.map(\.text).joined(separator: "\n") == CaptionBreaker.layout(raw))
    #expect(abs((items.first?.end ?? 0) - (items.last?.start ?? 99)) < 0.0001)
    #expect(CaptionBreaker.recent(items, draft: "大家有问题吗") == "然后我们一起确认下周的具体发布日期\n大家有问题吗")
    #expect(CaptionBreaker.recent(items, draft: "收到。\n谢谢。") == "收到。\n谢谢。")
}

@Test func timingKeepsShortBreathsTogether() {
    func parts(_ pause: Double) -> [Caption] {
        let one = Word(text: "报告已经整理完毕", start: 0, end: 2)
        let two = Word(text: "我们明天继续讨论", start: 2 + pause, end: 5)
        let input = Caption(start: 0, end: 5, text: one.text + two.text, words: [one,two])
        return input.split(using: Vocabulary(""))
    }
    #expect(parts(0.16).count == 1)
    let result = parts(0.78)
    #expect(result.map(\.text) == ["报告已经整理完毕", "我们明天继续讨论"])
    #expect(abs((result.last?.start ?? 0) - 2.78) < 0.001)
    #expect(result.first?.end == 2)
}

@Test func breakAtClauseAndKeepNumbers() {
    let raw = "今天是二零二六年十二月二十四日，请大家在下午三点前提交报告。"
    #expect(CaptionBreaker.layout(raw) == "今天是二零二六年十二月二十四日，\n请大家在下午三点前提交报告。")
    let never = "这是一个没有标点也没有明显停顿的连续语音片段需要在恰当的词语之间分成易于阅读的若干行"
    let result = CaptionBreaker.layout(never).split(separator: "\n")
    #expect(result.count >= 2)
    #expect(result.joined() == never)
    #expect(result.allSatisfy { $0.count <= 23 && $0.count >= 3 })
}

@Test func contiguousModelTimesUseMeasuredPauses() {
    let raw = "报告已经整理完毕我们明天继续讨论"
    let input = Caption(start: 0, end: 8, text: raw, words: [
        Word(text: "报告已经整理完毕", start: 0, end: 4),
        Word(text: "我们明天继续讨论", start: 4, end: 8)
    ])
    let result = input.split(using: Vocabulary(""), pauses: [4.05..<4.6])
    #expect(result.map(\.text) == ["报告已经整理完毕", "我们明天继续讨论"])
    #expect(result.map(\.start) == [0, 4])
}

@Test func dragAnywhereAndClickWithoutMoving() {
    for height in [99.0, 119, 145] {
        let size = CGSize(width: 640, height: height)
        for (i,action) in CaptionCommand.allCases.enumerated() {
            for x in [453.0, 474, 495] {
                for y in [4.0, 23, 42] {
                    let at = CGPoint(x: x + Double(i)*44, y: height-y)
                    var grab = CaptionGrab(point: at, origin: .zero)
                    #expect(grab.drag(to: CGPoint(x: at.x+1, y: at.y)) == nil)
                    #expect(grab.click(at: at, in: size) == action)
                    #expect(grab.drag(to: CGPoint(x: at.x+60, y: at.y+25)) == CGPoint(x: 60, y: 25))
                    #expect(grab.click(at: at, in: size) == nil)
                }
            }
        }
        for at in [CGPoint(x: 320, y: height-20), CGPoint(x: 6, y: 55), CGPoint(x: 611, y: 26)] {
            #expect(CaptionCommand.hit(at, in: size) == nil)
            var grab = CaptionGrab(point: at, origin: .zero)
            #expect(grab.drag(to: CGPoint(x: at.x-14, y: at.y)) == CGPoint(x: -14, y: 0))
        }
    }
}

@Test func balanceBeforeNextFullStop() {
    let meeting = "我们今天先把会议纪要发出去，好吗？明天继续讨论。"
    #expect(CaptionBreaker.layout(meeting) == "我们今天先把会议纪要发出去，好吗？\n明天继续讨论。")
    let send = "如果今天没有其他问题，我们就把材料发给客户，谢谢。"
    #expect(CaptionBreaker.layout(send) == "如果今天没有其他问题，\n我们就把材料发给客户，谢谢。")
    let payment = "请把报销金额改为12,345.67元，明天上午10:30之前发给我。"
    let layout = CaptionBreaker.layout(payment)
    #expect(layout.contains("12,345.67元") && layout.contains("10:30"))
    #expect(layout.replacingOccurrences(of: "\n", with: "") == payment)
}

@Test func rollingPreviewAllowsCorrections() {
    var preview = CaptionPreview()
    let seed = "已经收到大家提交的会议文件然后请大家确认明天下午的安排"
    let first = preview.update(seed)
    #expect(first.contains("\n"))
    _ = preview.update(seed + "和")
    let next = preview.update(seed + "和下周的工作计划")
    #expect(first.split(separator: "\n").first == next.split(separator: "\n").first)
    let revision = "已经收到通知。请等一下。"
    #expect(preview.update(revision) == "已经收到通知。\n请等一下。")
    #expect(preview.update("") == "")
}

@Test func backgroundOpacityRange() {
    #expect(CaptionAppearance.normalized(-0.1) == 0)
    #expect(CaptionAppearance.normalized(.nan) == 0)
    #expect(CaptionAppearance.normalized(1.1) == 1)
    let values = (0...100).map { CaptionAppearance.shade(Double($0) / 100, reduceTransparency: false) }
    #expect(values.first == 0)
    #expect(values.last == 1)
    #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
    #expect(CaptionAppearance.shade(0, reduceTransparency: true) == 1)
}

@Test @MainActor func clearGlassHasNoInteriorFill() throws {
    for level in [0.0, 0.45, 1.0] {
        let surface = CaptionGlass(opacity: level, frost: 0)
            .frame(width: 320, height: 112)
        let image = try #require(ImageRenderer(content: surface).cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        let center = try #require(pixels.colorAt(x: 160, y: 56))
        let expected = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : level
        #expect(abs(center.alphaComponent - expected) < 0.01)
    }
}
