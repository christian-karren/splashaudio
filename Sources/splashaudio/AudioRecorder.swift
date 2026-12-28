import AVFoundation

final class AudioRecorder {
    struct Recording {
        let audioURL: URL?
    }

    private var engine: AVAudioEngine?
    private var capture: LiveCapture?
    private var recorder: AVAudioRecorder?
    /// Set when the last start couldn't record from the chosen microphone and used the system default.
    private(set) var replacedChosenMicrophone = false

    func start() throws -> StreamingBuffer? {
        let chosen = Microphones.selected()
        replacedChosenMicrophone = chosen != nil
        if let device = chosen.flatMap({ Microphones.deviceID(forUID: $0.uid) }) {
            do {
                let stream = try startLive(device: device)
                replacedChosenMicrophone = false
                return stream
            } catch {
                NSLog("splashaudio: couldn't record from the chosen microphone: \(error)")
            }
        }
        guard Microphones.hasDefaultInput else {
            throw NSError(
                domain: "splashaudio.AudioRecorder",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "No microphone is available."]
            )
        }
        do {
            return try startLive(device: nil)
        } catch {
            NSLog("splashaudio: live capture unavailable, using file recording: \(error)")
            try startFile()
            return nil
        }
    }

    private func startLive(device: AudioDeviceID?) throws -> StreamingBuffer {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if var device {
            guard let unit = input.audioUnit, AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &device, UInt32(MemoryLayout<AudioDeviceID>.size)
            ) == noErr else { throw StreamingBuffer.Failure.conversionFailed }
        }
        // After switching devices only the input side reports the new hardware's format.
        let format = device == nil ? input.outputFormat(forBus: 0) : input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw StreamingBuffer.Failure.conversionFailed
        }
        let url = Self.recordingURL(extension: "caf")
        do {
            let capture = try LiveCapture(format: format, url: url)
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                capture.append(buffer)
            }
            do {
                try engine.start()
            } catch {
                input.removeTap(onBus: 0)
                engine.stop()
                _ = capture.finish()
                throw error
            }
            self.engine = engine
            self.capture = capture
            return capture.stream
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func recordingURL(extension fileExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("splashaudio-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
    }

    private func startFile() throws {
        let url = Self.recordingURL(extension: "wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: DictationAudio.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.prepareToRecord(), recorder.record() else {
                throw NSError(
                    domain: "splashaudio.AudioRecorder",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Recorder refused to start. Check microphone permission in System Settings."]
                )
            }
            self.recorder = recorder
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func stop() -> Recording? {
        if let engine, let capture {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            self.capture = nil
            return Recording(audioURL: capture.finish())
        }
        guard let recorder else { return nil }
        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        return Recording(audioURL: url)
    }
}

private final class LiveCapture {
    let stream = StreamingBuffer()

    private let lock = NSLock()
    private let url: URL
    private let converter: AVAudioConverter
    private var file: AVAudioFile?
    private var streamHealthy = true
    private var stopped = false

    init(format: AVAudioFormat, url: URL) throws {
        guard let mono = AVAudioFormat(
            standardFormatWithSampleRate: Double(DictationAudio.sampleRate), channels: 1
        ), let converter = AVAudioConverter(from: format, to: mono) else {
            throw StreamingBuffer.Failure.conversionFailed
        }
        self.url = url
        self.converter = converter
        file = try AVAudioFile(
            forWriting: url, settings: format.settings,
            commonFormat: format.commonFormat, interleaved: format.isInterleaved
        )
    }

    func append(_ input: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        do {
            try file?.write(from: input)
        } catch {
            NSLog("splashaudio: backup recording failed: \(error)")
            file = nil
        }
        convert(input)
    }

    func finish() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        stopped = true
        convert(nil)
        stream.finish()
        let hasBackup = file != nil
        file = nil
        if hasBackup { return url }
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    private func convert(_ input: AVAudioPCMBuffer?) {
        guard streamHealthy else { return }
        let frames = Double(input?.frameLength ?? 0)
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount((frames * ratio).rounded(.up) + 256)
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else {
            failStream()
            return
        }
        var pending = input
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if let buffer = pending {
                pending = nil
                inputStatus.pointee = .haveData
                return buffer
            }
            inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
            return nil
        }
        guard status != .error, let channel = output.floatChannelData?.pointee else {
            failStream()
            return
        }
        stream.append(Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength))))
    }

    private func failStream() {
        streamHealthy = false
        stream.fail()
    }
}
