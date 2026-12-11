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
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioURL.path)
        guard let range = DictationAudio.decodingRange(in: samples) else { return nil }
        let results = try await decode(Array(samples[range]))
        return DictationAudio.transcript(from: results.map(\.text))
    }

    func transcribeStream(_ buffer: StreamingBuffer) async throws -> String? {
        var transcript = StreamingTranscript()
        var lastAttempt = 0
        while true {
            let snapshot = try buffer.snapshot()
            if !snapshot.finished && snapshot.end - lastAttempt < DictationAudio.sampleRate {
                try await Task.sleep(nanoseconds: 50_000_000)
                continue
            }
            lastAttempt = snapshot.end
            if let range = DictationAudio.decodingRange(in: snapshot.samples),
               snapshot.start + range.upperBound > transcript.decodedThrough {
                let results = try await decode(Array(snapshot.samples[range]))
                let offset = snapshot.start + range.lowerBound
                let segments = results.flatMap(\.segments).map {
                    StreamingTranscript.Segment(
                        end: offset + Int(($0.end * Float(DictationAudio.sampleRate)).rounded()),
                        text: $0.text
                    )
                }
                transcript.update(
                    segments: segments,
                    decodedThrough: snapshot.start + range.upperBound,
                    capturedThrough: snapshot.end,
                    final: snapshot.finished
                )
                if !snapshot.finished {
                    buffer.discard(through: transcript.confirmedThrough)
                }
            }
            if snapshot.finished { return transcript.text }
        }
    }

    private func decode(_ samples: [Float]) async throws -> [TranscriptionResult] {
        guard let pipeline else { throw Failure.modelNotLoaded }
        return try await pipeline.transcribe(
            audioArray: samples,
            decodeOptions: DecodingOptions(skipSpecialTokens: true, windowClipTime: 0)
        )
    }
}
