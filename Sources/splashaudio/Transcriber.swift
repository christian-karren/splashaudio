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

        var upgradeTitle: String {
            switch self {
            case .downloading(let percent): return "Downloading the higher-accuracy model — \(percent)%."
            case .loading: return "Preparing the higher-accuracy model…"
            }
        }
    }

    struct StreamResult {
        let text: String?
        let lastDecodeSamples: Int
    }

    enum Failure: Error {
        case modelNotLoaded
        case invalidStarterModel
    }

    private struct ModelLoadFailure: LocalizedError {
        let folder: URL
        let underlying: Error

        var errorDescription: String? {
            """
            Could not load the local model: \(underlying.localizedDescription)

            If the files are damaged, remove the model folder below, then retry while connected to the internet:
            \(folder.path)
            """
        }
    }

    private static let modelRepository = "argmaxinc/whisperkit-coreml"
    private var model: DictationModel?

    func currentModel() throws -> DictationModel {
        guard let model else { throw Failure.modelNotLoaded }
        return model
    }

    func loadStarterModel(from folder: URL) async throws {
        model = try await Self.loadStarterModel(from: folder) { folder in
            try await Self.makeModel(WhisperKitConfig(
                model: "openai_whisper-tiny.en",
                modelFolder: folder.path,
                tokenizerFolder: folder,
                verbose: false,
                logLevel: .error,
                load: true,
                download: false
            ))
        }
    }

    static func loadStarterModel<Model>(
        from folder: URL, load: (URL) async throws -> Model
    ) async throws -> Model {
        guard modelFiles(in: folder).allSatisfy(isNonemptyFile),
              tokenizerFiles(in: folder).allSatisfy(isJSONFile) else {
            throw Failure.invalidStarterModel
        }
        return try await load(folder)
    }

    func loadModel(onProgress: @escaping @Sendable (ModelProgress) -> Void = { _ in }) async throws {
        let model = UserDefaults.standard.string(forKey: "DictationModel") == "base.en"
            ? "openai_whisper-base.en"
            : "openai_whisper-small.en"
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let cache = support.appendingPathComponent("Splash Audio", isDirectory: true)
        let upgrade = Task.detached(priority: .utility) {
            try await Self.prepareModel(variant: model, cache: cache, onProgress: onProgress)
        }
        self.model = try await withTaskCancellationHandler {
            try await upgrade.value
        } onCancel: {
            upgrade.cancel()
        }
        NSLog("splashaudio: \(model) warmed and ready")
    }

    private static func prepareModel(
        variant model: String, cache: URL, onProgress: @escaping @Sendable (ModelProgress) -> Void
    ) async throws -> DictationModel {
        try await Self.loadModel(variant: model, cache: cache, download: {
            try await WhisperKit.download(variant: model, downloadBase: cache, from: Self.modelRepository) { progress in
                onProgress(ModelProgress(downloadFraction: progress.fractionCompleted))
            }
        }, load: { modelFolder in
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
            do {
                return try await makeModel(config)
            } catch {
                throw ModelLoadFailure(folder: modelFolder, underlying: error)
            }
        }, downloadTokenizer: { modelFolder in
            onProgress(.loading)
            let variant: ModelVariant = model == "openai_whisper-base.en" ? .baseEn : .smallEn
            _ = try await ModelUtilities.loadTokenizer(for: variant, tokenizerFolder: modelFolder)
        })
    }

    private static func makeModel(_ config: WhisperKitConfig) async throws -> DictationModel {
        let model = DictationModel(pipeline: try await WhisperKit(config))
        try await model.warmUp()
        return model
    }

    static func loadModel<Model>(
        variant: String, cache: URL, download: () async throws -> URL, load: (URL) async throws -> Model,
        downloadTokenizer: (URL) async throws -> Void
    ) async throws -> Model {
        let folder = cache.appendingPathComponent("models/\(modelRepository)/\(variant)", isDirectory: true)
        let missing = try removeInvalidFiles(modelFiles(in: folder), validating: isNonemptyFile)
        let candidate = missing ? try await download() : folder
        try await prepareTokenizer(in: candidate, variant: variant, download: downloadTokenizer)
        do {
            return try await load(candidate)
        } catch {
            try Task.checkCancellation()
            return try await replaceModel(in: candidate, download: download) { downloaded in
                try await prepareTokenizer(in: downloaded, variant: variant, download: downloadTokenizer)
                return try await load(downloaded)
            }
        }
    }

    private static func replaceModel<Model>(
        in folder: URL, download: () async throws -> URL, load: (URL) async throws -> Model
    ) async throws -> Model {
        let files = FileManager.default
        let backup = folder.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        // The Hub downloader skips existing files, even if they are corrupt.
        try files.moveItem(at: folder, to: backup)
        let model: Model
        do {
            model = try await load(download())
        } catch {
            if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
            try files.moveItem(at: backup, to: folder)
            throw error
        }
        try? files.removeItem(at: backup)
        return model
    }

    private static func modelFiles(in folder: URL) -> [URL] {
        let components = ["AudioEncoder", "MelSpectrogram", "TextDecoder"]
        return components.flatMap { component in
            let model = ModelUtilities.detectModelURL(inFolder: folder, named: component)
            var compiledFiles = ["coremldata.bin", "model.mil", "metadata.json", "weights/weight.bin", "analytics/coremldata.bin"]
            if component != "MelSpectrogram" { compiledFiles.append("model.mlmodel") }
            return model.pathExtension == "mlmodelc" ? compiledFiles.map { model.appendingPathComponent($0) } : [model]
        }
    }

    private static func prepareTokenizer(in modelFolder: URL, variant: String, download: (URL) async throws -> Void) async throws {
        let tokenizer = variant.replacingOccurrences(of: "openai_", with: "", options: .anchored)
        let repoFolder = modelFolder.appendingPathComponent("models/openai/\(tokenizer)", isDirectory: true)
        let repoFiles = tokenizerFiles(in: repoFolder)
        let repoIncomplete = try removeInvalidFiles(repoFiles, validating: isJSONFile)
        if !repoIncomplete { return }

        let bundledFiles = tokenizerFiles(in: modelFolder)
        if bundledFiles.allSatisfy(isJSONFile) {
            // WhisperKit prefers the repo-based cache whenever its tokenizer.json exists.
            if FileManager.default.fileExists(atPath: repoFiles[0].path) {
                try FileManager.default.removeItem(at: repoFiles[0])
            }
            return
        }
        try await download(modelFolder)
    }

    private static func tokenizerFiles(in folder: URL) -> [URL] {
        ["tokenizer.json", "tokenizer_config.json", "config.json"].map { folder.appendingPathComponent($0) }
    }

    private static func removeInvalidFiles(_ urls: [URL], validating isValid: (URL) -> Bool) throws -> Bool {
        var missing = false
        for url in urls where !isValid(url) {
            missing = true
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        return missing
    }

    private static func isNonemptyFile(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return values.isRegularFile == true && (values.fileSize ?? 0) > 0
    }

    private static func isJSONFile(_ file: URL) -> Bool {
        guard isNonemptyFile(file), let data = try? Data(contentsOf: file) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }
}

actor DictationModel {
    private let pipeline: WhisperKit

    fileprivate init(pipeline: WhisperKit) {
        self.pipeline = pipeline
    }

    fileprivate func warmUp() async throws {
        let _: [TranscriptionResult] = try await pipeline.transcribe(
            audioArray: [Float](repeating: 0, count: DictationAudio.sampleRate),
            decodeOptions: DecodingOptions(temperatureFallbackCount: 0, sampleLength: 16)
        )
    }

    func transcribe(audioURL: URL) async throws -> String? {
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioURL.path)
        guard let range = DictationAudio.decodingRange(in: samples) else { return nil }
        let results = try await decode(Array(samples[range]), with: pipeline)
        return DictationAudio.transcript(from: results.map(\.text))
    }

    func transcribeStream(_ buffer: StreamingBuffer) async throws -> Transcriber.StreamResult {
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
                    with: pipeline,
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
                return Transcriber.StreamResult(text: transcript.text, lastDecodeSamples: lastDecodeSamples)
            }
        }
    }

    private static func sampleIndex(_ seconds: Float) -> Int {
        Int((seconds * Float(DictationAudio.sampleRate)).rounded())
    }

    private func decode(
        _ samples: [Float], with pipeline: WhisperKit, wordTimestamps: Bool = false, prefixTokens: [Int] = []
    ) async throws -> [TranscriptionResult] {
        let windowSamples = pipeline.featureExtractor.windowSamples ?? Constants.defaultWindowSamples
        let fitsOneWindow = samples.count <= windowSamples
        let prefix = fitsOneWindow && !prefixTokens.isEmpty ? prefixTokens : nil
        return try await pipeline.transcribe(
            audioArray: samples,
            decodeOptions: DecodingOptions(
                temperatureFallbackCount: 1,
                sampleLength: Self.decodeTokenLimit(sampleCount: samples.count, prefixCount: prefix?.count ?? 0),
                skipSpecialTokens: true,
                wordTimestamps: wordTimestamps,
                windowClipTime: 0,
                // WhisperKit reuses the forced prefix for each decoder window.
                prefixTokens: prefix
            )
        )
    }

    static func decodeTokenLimit(sampleCount: Int, prefixCount: Int) -> Int {
        let seconds = Double(sampleCount) / Double(DictationAudio.sampleRate)
        let tokens = min(192, max(32, Int((seconds * 8).rounded(.up)) + 16))
        return min(Constants.maxTokenContext - 1, tokens + prefixCount)
    }
}
