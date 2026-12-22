import Foundation
import WhisperKit

actor Transcriber {
    enum ModelProgress {
        case downloading(percent: Int)
        case loading

        init(downloadFraction: Double) {
            let fraction = downloadFraction.isFinite ? min(1, max(0, downloadFraction)) : 0
            self = .downloading(percent: Int(fraction * 100))
        }

        var title: String {
            switch self {
            case .downloading(let percent): return "Downloading model — \(percent)%"
            case .loading: return "Loading model…"
            }
        }
    }

    struct StreamResult {
        let text: String?
        let lastDecodeSamples: Int
    }

    enum Failure: Error {
        case modelNotLoaded
    }

    private var pipeline: WhisperKit?

    func loadModel(onProgress: @escaping @Sendable (ModelProgress) -> Void = { _ in }) async throws {
        let model = UserDefaults.standard.string(forKey: "DictationModel") == "base.en"
            ? "openai_whisper-base.en"
            : "openai_whisper-small.en"
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let cache = support.appendingPathComponent("Splash Audio", isDirectory: true)
        let modelFolder = try await WhisperKit.download(variant: model, downloadBase: cache) { progress in
            onProgress(ModelProgress(downloadFraction: progress.fractionCompleted))
        }
        onProgress(.loading)
        let config = WhisperKitConfig(
            model: model,
            downloadBase: cache,
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .error,
            load: true,
            download: false
        )
        pipeline = try await WhisperKit(config)
    }

    func transcribe(audioURL: URL) async throws -> String? {
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioURL.path)
        guard let range = DictationAudio.decodingRange(in: samples) else { return nil }
        let results = try await decode(Array(samples[range]))
        return DictationAudio.transcript(from: results.map(\.text))
    }

    func transcribeStream(_ buffer: StreamingBuffer) async throws -> StreamResult {
        var transcript = StreamingTranscript()
        var lastAttempt = 0
        var lastDecodeSamples = 0
        while true {
            let snapshot = try buffer.snapshot()
            if !snapshot.finished && snapshot.end - lastAttempt < DictationAudio.sampleRate {
                try await Task.sleep(nanoseconds: 50_000_000)
                continue
            }
            lastAttempt = snapshot.end
            if let active = DictationAudio.decodingRange(in: snapshot.samples),
               snapshot.start + active.upperBound > transcript.decodedThrough {
                let start = transcript.prefixTokens.isEmpty ? active.lowerBound : 0
                let range = start..<active.upperBound
                let results = try await decode(
                    Array(snapshot.samples[range]),
                    wordTimestamps: !snapshot.finished,
                    prefixTokens: transcript.prefixTokens
                )
                lastDecodeSamples = range.count
                let offset = snapshot.start + start
                let end = snapshot.start + range.upperBound
                let words = results.flatMap(\.allWords)
                if !snapshot.finished && !words.isEmpty {
                    transcript.update(
                        words: words.map {
                            .init(
                                start: offset + Self.sampleIndex($0.start),
                                end: offset + Self.sampleIndex($0.end),
                                text: $0.word,
                                tokens: $0.tokens
                            )
                        },
                        decodedThrough: end,
                        capturedThrough: snapshot.end
                    )
                } else {
                    transcript.update(
                        segments: results.flatMap(\.segments).map {
                            .init(end: offset + Self.sampleIndex($0.end), text: $0.text)
                        },
                        decodedThrough: end,
                        capturedThrough: snapshot.end,
                        final: snapshot.finished
                    )
                }
                if !snapshot.finished {
                    buffer.discard(through: transcript.confirmedThrough)
                }
            }
            if snapshot.finished {
                return StreamResult(text: transcript.text, lastDecodeSamples: lastDecodeSamples)
            }
        }
    }

    private static func sampleIndex(_ seconds: Float) -> Int {
        Int((seconds * Float(DictationAudio.sampleRate)).rounded())
    }

    private func decode(
        _ samples: [Float], wordTimestamps: Bool = false, prefixTokens: [Int] = []
    ) async throws -> [TranscriptionResult] {
        guard let pipeline else { throw Failure.modelNotLoaded }
        let windowSamples = pipeline.featureExtractor.windowSamples ?? Constants.defaultWindowSamples
        let fitsOneWindow = samples.count <= windowSamples
        return try await pipeline.transcribe(
            audioArray: samples,
            decodeOptions: DecodingOptions(
                skipSpecialTokens: true,
                wordTimestamps: wordTimestamps,
                windowClipTime: 0,
                // WhisperKit reuses the forced prefix for each decoder window.
                prefixTokens: fitsOneWindow && !prefixTokens.isEmpty ? prefixTokens : nil
            )
        )
    }
}
