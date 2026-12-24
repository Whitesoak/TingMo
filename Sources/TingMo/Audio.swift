import AVFoundation
import Accelerate
import CoreAudio
import Speech

/// The HAL owns its buffers only during the callback. Hand copies to a serial
/// converter so model work and sample-rate conversion stay off the audio thread.
final class AudioFeed: @unchecked Sendable {
    struct Meter: Sendable {
        let seconds: Double
        let level: Double
    }
    private struct OwnedPCM: @unchecked Sendable { let pcm: AVAudioPCMBuffer }
    private let queue = DispatchQueue(label: "TingMo.resample", qos: .userInitiated)
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var frames: Int64 = 0
    private var nextMeter = 0.0
    private var quietSince: Double?
    private var quietIntervals: [Range<Double>] = []
    private var energy = 0.0
    private var energyFrames = 0
    private var peakDB = -30.0

    // Keep only pause times. Apple's word ranges often touch even across
    // clearly audible pauses, so end-to-start differences alone are insufficient.
    func pauses(from start: Double, to end: Double) -> [Range<Double>] {
        queue.sync { quietIntervals.filter { $0.upperBound > start && $0.lowerBound < end } }
    }

    private func measure(_ samples: UnsafePointer<Float>, count: Int, scale: Double) {
        let block = max(1, Int(target.sampleRate / 50))
        var i = 0
        while i < count {
            let n = min(count-i, block-energyFrames)
            var power: Float = 0
            vDSP_svesq(samples.advanced(by: i), 1, &power, vDSP_Length(n))
            energy += Double(power) * scale * scale
            i += n
            energyFrames += n
            if energyFrames < block { continue }
            let t = Double(frames + Int64(i-block)) / target.sampleRate
            let db = 10 * log10(max(1e-10, energy / Double(block)))
            peakDB = max(db, peakDB - 0.035)
            if db < min(-50, max(-67, peakDB - 31)) {
                if quietSince == nil { quietSince = t }
            } else if let since = quietSince {
                if t-since >= 0.14 {
                    quietIntervals.append(since..<t)
                    quietIntervals.removeAll { $0.upperBound < t-120 }
                }
                quietSince = nil
            }
            energy = 0
            energyFrames = 0
        }
    }
    private var done = false
    private let report: @Sendable (Meter) -> Void
    private let fail: @Sendable (String) -> Void
    let stream: AsyncStream<AnalyzerInput>
    private let preview: AsyncStream<AnalyzerInput>.Continuation?
    private let sink: AsyncStream<AnalyzerInput>.Continuation

    init(target: AVAudioFormat, preview: AsyncStream<AnalyzerInput>.Continuation? = nil,
         report: @escaping @Sendable (Meter) -> Void,
         fail: @escaping @Sendable (String) -> Void) {
        self.target = target
        self.preview = preview
        self.report = report
        self.fail = fail
        (stream, sink) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(2000))
    }

    var seconds: Double { queue.sync { Double(frames) / target.sampleRate } }

    func push(_ source: AVAudioPCMBuffer) {
        guard source.frameLength > 0, let copy = AVAudioPCMBuffer(
            pcmFormat: source.format, frameCapacity: source.frameLength
        ) else { return }
        copy.frameLength = source.frameLength
        let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (input, output) in zip(src, dst) {
            guard let a = input.mData, let b = output.mData, input.mDataByteSize <= output.mDataByteSize else { return }
            memcpy(b, a, Int(input.mDataByteSize))
        }
        let owned = OwnedPCM(pcm: copy)
        queue.async { [self] in convert(owned.pcm) }
    }

    private func convert(_ pcm: AVAudioPCMBuffer) {
        guard !done else { return }
        if converter?.inputFormat != pcm.format {
            converter = AVAudioConverter(from: pcm.format, to: target)
            converter?.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            converter?.downmix = true
        }
        let count = ceil(Double(pcm.frameLength) * target.sampleRate / pcm.format.sampleRate)
        guard let converter, let output = AVAudioPCMBuffer(
            pcmFormat: target, frameCapacity: AVAudioFrameCount(count) + 64
        ) else { abort("当前音频格式无法转换，请换一个声音来源。"); return }

        var error: NSError?
        var sent = false
        let status = converter.convert(to: output, error: &error) { _, flag in
            if sent { flag.pointee = .noDataNow; return nil }
            sent = true
            flag.pointee = .haveData
            return pcm
        }
        guard status != .error else { abort(error?.localizedDescription ?? "音频转换失败。"); return }
        guard output.frameLength > 0 else { return }
        let countOut = Int(output.frameLength)
        let stamp = Double(frames + Int64(countOut)) / target.sampleRate
        var rms: Float = 0
        if let samples = output.floatChannelData?[0] {
            measure(samples, count: countOut, scale: 1)
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(countOut))
        } else if let samples = output.int16ChannelData?[0] {
            var floats = [Float](repeating: 0, count: countOut)
            vDSP_vflt16(samples, 1, &floats, 1, vDSP_Length(countOut))
            measure(floats, count: countOut, scale: 1.0 / 32768)
            vDSP_rmsqv(floats, 1, &rms, vDSP_Length(countOut))
            rms /= 32768
        }
        frames += Int64(countOut)
        if stamp >= nextMeter {
            nextMeter = stamp + 0.045
            let db = 20 * log10(max(0.00001, Double(rms)))
            report(Meter(seconds: stamp, level: min(1, max(0, (db + 60) / 55))))
        }
        let input = AnalyzerInput(buffer: output)
        preview?.yield(input)
        if case .dropped = sink.yield(input) {
            abort("识别速度跟不上输入，已停止采集。请关闭占用资源的程序再试。")
        }
    }

    private func abort(_ reason: String) {
        done = true
        sink.finish()
        preview?.finish()
        fail(reason)
    }

    func finish() {
        queue.sync {
            guard !done else { return }
            done = true
            // Flush the sample-rate converter's remaining filter delay.
            if let converter, let tail = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096) {
                _ = converter.convert(to: tail, error: nil) { _, status in
                    status.pointee = .endOfStream
                    return nil
                }
                if tail.frameLength > 0 { sink.yield(AnalyzerInput(buffer: tail)) }
            }
            sink.finish()
            preview?.finish()
        }
    }
}

@MainActor protocol AudioCapture: AnyObject {
    func start(_ feed: AudioFeed) async throws
    func stop()
}

@MainActor final class Microphone: AudioCapture {
    private let engine = AVAudioEngine()
    private var installed = false
    private var observer: NSObjectProtocol?
    var onDisconnect: (@MainActor () -> Void)?

    func start(_ feed: AudioFeed) async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else {
            throw AppError("没有找到麦克风。请连接输入设备，或选择系统声音。")
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw AppError("请在系统设置的「隐私与安全性 → 麦克风」中允许听墨访问。")
        }
        try Task.checkCancellation()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw AppError("麦克风不可用，请检查系统的声音输入设置。")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(feed))
        installed = true
        engine.prepare()
        try engine.start()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if let self, self.installed, !self.engine.isRunning { self.onDisconnect?() }
            }
        }
    }

    nonisolated private static func tap(_ feed: AudioFeed) -> AVAudioNodeTapBlock {
        { buffer, _ in feed.push(buffer) }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if installed {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
    }
}

/// A private, audio-only Core Audio process tap. No screen stream or loopback driver.
@MainActor final class SystemPlayback: AudioCapture {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "TingMo.tap", qos: .userInteractive)

    func start(_ feed: AudioFeed) async throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "听墨 · 系统声音"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: asbd))
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &asbd))
        guard let format = AVAudioFormat(streamDescription: &asbd), format.sampleRate > 0 else {
            throw AppError("无法读取系统输出格式。")
        }
        let spec: [String: Any] = [
            kAudioAggregateDeviceNameKey: "听墨 · 音频输入",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ] as [String: Any]]
        ]
        try check(AudioHardwareCreateAggregateDevice(spec as CFDictionary, &device))
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, ioQueue, Self.callback(format, feed)))
        try check(AudioDeviceStart(device, proc))
    }

    nonisolated private static func callback(_ format: AVAudioFormat, _ feed: AudioFeed) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            guard input.pointee.mNumberBuffers > 0, input.pointee.mBuffers.mDataByteSize > 0,
                  let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil)
            else { return }
            feed.push(pcm)
        }
    }

    private func check(_ status: OSStatus) throws {
        guard status == noErr else {
            throw AppError("系统声音接入失败（\(status)）。请在「隐私与安全性 → 屏幕与系统录音」中允许听墨录制系统音频，再重新打开应用。")
        }
    }

    func stop() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = kAudioObjectUnknown
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = kAudioObjectUnknown
        }
    }
}
