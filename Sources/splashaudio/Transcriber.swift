import CoreML
import FluidAudio
import Foundation

actor Transcriber {
    enum ModelSource: Equatable {
        case bundled(URL)
        case applicationSupport

        static func current(bundleURL: URL, resourceURL: URL?) -> Self {
            guard bundleURL.pathExtension == "app" else { return .applicationSupport }
            return .bundled((resourceURL ?? bundleURL.appendingPathComponent("Contents/Resources"))
                .appendingPathComponent("Models", isDirectory: true))
        }
    }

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

    func loadModel(
        from source: ModelSource = ModelSource.current(bundleURL: Bundle.main.bundleURL, resourceURL: Bundle.main.resourceURL),
        onProgress: @escaping @Sendable (ModelProgress) -> Void = { _ in }
    ) async throws {
        let start = ContinuousClock.now
        switch source {
        case .bundled(let directory):
            onProgress(.loading)
            model = try await DictationModel(bundledAt: directory)
        case .applicationSupport:
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let models = support.appendingPathComponent("Splash Audio/Models", isDirectory: true)
            model = try await DictationModel(downloadTo: models) { onProgress(ModelProgress($0)) }
        }
        NSLog("splashaudio: speech model ready after \(start.duration(to: .now))")
    }
}

actor DictationModel {
    private static let minimumSamples = DictationAudio.sampleRate
    private let speechRecognizer = AsrManager()
    private let voiceDetector: VadManager

    fileprivate init(bundledAt directory: URL) async throws {
        async let vad = Self.loadBundledVAD(at: directory)
        let models = try AsrModels.loadLocal(
            from: directory.appendingPathComponent("parakeet-tdt-0.6b-v2", isDirectory: true), version: .v2
        )
        try await speechRecognizer.loadModels(models)
        voiceDetector = try await vad
        try await warmUp()
    }

    fileprivate init(downloadTo directory: URL, progress: @escaping ProgressHandler) async throws {
        let models = try await AsrModels.downloadAndLoad(
            to: directory.appendingPathComponent("parakeet-tdt-0.6b-v2", isDirectory: true),
            version: .v2, progressHandler: progress
        )
        try await speechRecognizer.loadModels(models)
        voiceDetector = try await VadManager(modelDirectory: directory.deletingLastPathComponent())
        try await warmUp()
    }

    private static func loadBundledVAD(at directory: URL) throws -> VadManager {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = VadConfig.default.computeUnits
        let url = directory.appendingPathComponent(ModelNames.VAD.sileroVadFile, isDirectory: true)
        return try VadManager(vadModel: MLModel(contentsOf: url, configuration: configuration))
    }

    private func warmUp() async throws {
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
