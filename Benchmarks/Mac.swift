import Foundation
import AVFoundation

@main @MainActor
enum Benchmark {
    static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in files.filter({ $0.pathExtension == "wav" }).sorted(by: { $0.path < $1.path }) {
            let input = try AVAudioFile(forReading: file)
            let engine = try await Recognition.prepare(.chinese, vocabulary: Vocabulary("")) { _ in }
            var final = ""
            let feed = try await engine.start(onText: { line, done in
                if done { final += line.text + "\n" }
            }, meter: { _ in }, failure: { fatalError($0) })
            while input.framePosition < input.length {
                let chunk = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 512)!
                try input.read(into: chunk)
                feed.push(chunk)
            }
            try await engine.finish()
            try final.write(to: file.deletingPathExtension().appendingPathExtension("mac"), atomically: true, encoding: .utf8)
        }
    }
}
