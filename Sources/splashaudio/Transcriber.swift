import Foundation
import WhisperKit

actor Transcriber {
    enum Failure: Error {
        case modelNotLoaded
    }

    private var pipeline: WhisperKit?

    func loadModel() async throws {
        let model = UserDefaults.standard.string(forKey: "DictationModel") == "base.en"
            ? "openai_whisper-base.en"
            : "openai_whisper-small.en"
        let config = WhisperKitConfig(
            model: model,
            verbose: false,
            logLevel: .error,
            load: true
        )
        pipeline = try await WhisperKit(config)
    }

    func transcribe(audioURL: URL) async throws -> String? {
        guard let pipeline else { throw Failure.modelNotLoaded }
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioURL.path)
        guard let range = DictationAudio.decodingRange(in: samples) else { return nil }

        var options = DecodingOptions()
        let clipSamples = Int(options.windowClipTime * Float(DictationAudio.sampleRate))
        if range.count <= clipSamples {
            // WhisperKit would skip the entire clip instead of decoding one window.
            options.windowClipTime = 0
        }
        let results: [TranscriptionResult] = try await pipeline.transcribe(
            audioArray: Array(samples[range]),
            decodeOptions: options
        )
        return DictationAudio.transcript(from: results.map(\.text))
    }
}
