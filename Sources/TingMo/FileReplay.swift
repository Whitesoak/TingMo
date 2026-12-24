#if DEBUG
import AVFAudio
import Foundation

/// Set TINGMO_DEMO to a local speech file in a debug build to exercise the UI
/// and the real streaming pipeline without requesting capture permissions.
@MainActor
final class FileReplay: AudioCapture {
    let path: String
    var ended: (() -> Void)?
    private var task: Task<Void, Never>?
    init(path: String) { self.path = path }

    func start(_ feed: AudioFeed) async throws {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        task = Task {
            let clock = ContinuousClock()
            let start = clock.now
            while !Task.isCancelled, file.framePosition < file.length {
                guard let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else { break }
                do { try file.read(into: pcm) } catch { break }
                feed.push(pcm)
                let offset = Double(file.framePosition) / pcm.format.sampleRate
                try? await clock.sleep(until: start.advanced(by: .seconds(offset)))
            }
            if !Task.isCancelled { ended?() }
        }
    }
    func stop() { task?.cancel() }
}
#endif
