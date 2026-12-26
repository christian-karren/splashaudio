import FluidAudio
import Foundation

actor Transcriber {
    enum ModelProgress {
        case downloading(percent: Int)
        case loading

        init(downloadFraction: Double) {
            let fraction = downloadFraction.isFinite ? min(1, max(0, downloadFraction)) : 0
            self = .downloading(percent: Int(fraction * 100))
        }

        init(_ progress: DownloadProgress) {
            // FluidAudio gives the download the first half of its range, and reports zero files when cached.
            guard case .downloading(_, let files) = progress.phase, files > 0 else {
                self = .loading
                return
            }
            self.init(downloadFraction: progress.fractionCompleted * 2)
        }

        var title: String {
            switch self {
            case .downloading(let percent): return "Downloading model — \(percent)%"
            case .loading: return "Loading model…"
            }
        }
    }

    private var model: DictationModel?

    /// Waits for the model, so that speech recorded while it loads (or before a retry) is kept.
    func readyModel() async throws -> DictationModel {
        while true {
            try Task.checkCancellation()
            if let model { return model }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func loadModel(onProgress: @escaping @Sendable (ModelProgress) -> Void = { _ in }) async throws {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let models = support.appendingPathComponent("Splash Audio/Models", isDirectory: true)
        let start = ContinuousClock.now
        model = try await DictationModel(directory: models) { onProgress(ModelProgress($0)) }
        NSLog("splashaudio: speech model ready after \(start.duration(to: .now))")
    }
}

actor DictationModel {
    private static let minimumSamples = DictationAudio.sampleRate
    private let speechRecognizer = AsrManager()
    private let voiceDetector: VadManager

    fileprivate init(directory: URL, progress: @escaping ProgressHandler) async throws {
        let models = try await AsrModels.downloadAndLoad(
            to: directory.appendingPathComponent("parakeet-tdt-0.6b-v2", isDirectory: true),
            version: .v2, progressHandler: progress
        )
        try await speechRecognizer.loadModels(models)
        voiceDetector = try await VadManager(modelDirectory: directory.deletingLastPathComponent())
        // The first inference is much slower than the rest; spend it before the user is waiting.
        _ = try await recognize([Float](repeating: 0, count: Self.minimumSamples))
    }

    func transcribe(_ samples: [Float]) async throws -> String? {
        guard !samples.isEmpty, try await containsSpeech(samples) else { return nil }
        let padding = [Float](repeating: 0, count: max(0, Self.minimumSamples - samples.count))
        let text = try await recognize(samples + padding)
        return text.isEmpty ? nil : text
    }

    func containsSpeech(_ samples: [Float]) async throws -> Bool {
        // Not segmentSpeech: its minimum duration drops speech that only starts in the last partial window.
        try await voiceDetector.process(samples).contains(where: \.isVoiceActive)
    }

    private func recognize(_ samples: [Float]) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: await speechRecognizer.decoderLayerCount)
        return try await speechRecognizer.transcribe(samples, decoderState: &state).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
