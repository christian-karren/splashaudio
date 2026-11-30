import AVFoundation

final class AudioRecorder {
    private var recorder: AVAudioRecorder?

    func start() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashaudio-\(UUID().uuidString)")
            .appendingPathExtension("wav")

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

    func stop() -> URL? {
        guard let recorder else { return nil }
        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        return url
    }
}
