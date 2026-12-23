import XCTest
@testable import splashaudio

final class ModelCacheTests: XCTestCase {
    private enum Failure: Error { case corrupt }
    private let variant = "openai_whisper-small.en"

    func testStarterUsesLocalModelAndTokenizer() async throws {
        let folder = try writeModel(in: makeCache())
        for name in ["config.json", "tokenizer.json", "tokenizer_config.json"] {
            try Data("{}".utf8).write(to: folder.appendingPathComponent(name))
        }
        let loaded = try await Transcriber.loadStarterModel(from: folder) { $0 }
        XCTAssertEqual(loaded, folder)
    }

    func testStarterRejectsMissingLocalTokenizerBeforeLoading() async throws {
        let folder = try writeModel(in: makeCache())
        do {
            _ = try await Transcriber.loadStarterModel(from: folder) { _ in
                XCTFail("An incomplete bundle must not call the starter loader")
            }
            XCTFail("An incomplete bundle should be rejected")
        } catch Transcriber.Failure.invalidStarterModel {}
    }

    func testCompleteCachedModelDoesNotCallDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let resolved = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTFail("Cached model should not need a download")
            throw URLError(.notConnectedToInternet)
        }, load: { $0 }, downloadTokenizer: unexpectedTokenizerDownload)
        XCTAssertEqual(resolved.path, folder.path)
    }

    func testIncompleteCachedModelUsesDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin"))
        let downloaded = cache.appendingPathComponent("downloaded")
        let resolved = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            try FileManager.default.copyItem(at: folder, to: downloaded)
            return downloaded
        }, load: { $0 }, downloadTokenizer: unexpectedTokenizerDownload)
        XCTAssertEqual(resolved, downloaded)
    }

    func testMissingModelMILResumesDownload() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let mil = folder.appendingPathComponent("TextDecoder.mlmodelc/model.mil")
        try FileManager.default.removeItem(at: mil)
        let loaded = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin").path))
            try Data([1]).write(to: mil)
            return folder
        }, load: { try Data(contentsOf: $0.appendingPathComponent("TextDecoder.mlmodelc/model.mil")) },
           downloadTokenizer: unexpectedTokenizerDownload)
        XCTAssertEqual(loaded, Data([1]))
    }

    func testCorruptCachedModelIsReplacedAndLoaded() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let path = "TextDecoder.mlmodelc/model.mil"
        try Data([2]).write(to: folder.appendingPathComponent(path))
        let loaded = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            return try self.writeModel(in: cache)
        }, load: {
            let data = try Data(contentsOf: $0.appendingPathComponent(path))
            guard data == Data([1]) else { throw Failure.corrupt }
            return data
        }, downloadTokenizer: unexpectedTokenizerDownload)
        XCTAssertEqual(loaded, Data([1]))
    }

    func testMixedCacheDamageIsRepairedInOneAttempt() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let missing = "TextDecoder.mlmodelc/model.mil"
        let corrupt = "TextDecoder.mlmodelc/weights/weight.bin"
        try FileManager.default.removeItem(at: folder.appendingPathComponent(missing))
        try Data([2]).write(to: folder.appendingPathComponent(corrupt))

        var downloads = 0
        let model = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            downloads += 1
            if downloads == 1 {
                XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(corrupt)), Data([2]))
                try Data([1]).write(to: folder.appendingPathComponent(missing))
                return folder
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            return try self.writeModel(in: cache)
        }, load: { candidate in
            XCTAssertEqual(try Data(contentsOf: candidate.appendingPathComponent(missing)), Data([1]))
            let weights = try Data(contentsOf: candidate.appendingPathComponent(corrupt))
            guard weights == Data([1]) else { throw Failure.corrupt }
            return weights
        }, downloadTokenizer: unexpectedTokenizerDownload)

        XCTAssertEqual(model, Data([1]))
        XCTAssertEqual(downloads, 2)
    }

    func testCorruptCachedModelIsRestoredIfRedownloadFails() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        do {
            _ = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                throw URLError(.notConnectedToInternet)
            }, load: { _ in throw Failure.corrupt }, downloadTokenizer: unexpectedTokenizerDownload)
            XCTFail("Failed download should surface its error")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("TextDecoder.mlmodelc/model.mil")), Data([1]))
    }

    func testMissingModelPropagatesDownloadFailure() async throws {
        let cache = try makeCache()
        do {
            _ = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
                throw URLError(.notConnectedToInternet)
            }, load: { $0 }, downloadTokenizer: unexpectedTokenizerDownload)
            XCTFail("A missing model should not resolve while offline")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
    }

    func testZeroByteModelFileIsRemovedAndRetryRedownloadsIt() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let mil = folder.appendingPathComponent("TextDecoder.mlmodelc/model.mil")
        try Data().write(to: mil)

        do {
            _ = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
                XCTAssertFalse(FileManager.default.fileExists(atPath: mil.path))
                throw URLError(.notConnectedToInternet)
            }, load: { $0 }, downloadTokenizer: unexpectedTokenizerDownload)
            XCTFail("Repair should fail while offline")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }

        let repaired = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: mil.path))
            try Data([1]).write(to: mil)
            return folder
        }, load: { _ in try Data(contentsOf: mil) }, downloadTokenizer: unexpectedTokenizerDownload)
        XCTAssertEqual(repaired, Data([1]))
    }

    func testInvalidTokenizerIsRepairedWithoutDownloadingTheModel() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let tokenizer = folder.appendingPathComponent("models/openai/whisper-small.en/tokenizer.json")
        let config = tokenizer.deletingLastPathComponent().appendingPathComponent("tokenizer_config.json")
        try Data("invalid JSON".utf8).write(to: tokenizer)
        try FileManager.default.removeItem(at: config)

        let restored = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTFail("Tokenizer repair should reuse the complete Core ML model")
            throw URLError(.notConnectedToInternet)
        }, load: { _ in try Data(contentsOf: tokenizer) }, downloadTokenizer: { modelFolder in
            XCTAssertEqual(modelFolder.path, folder.path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: tokenizer.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
            try Data("{}".utf8).write(to: tokenizer)
            try Data("{}".utf8).write(to: config)
        })
        XCTAssertEqual(restored, Data("{}".utf8))
    }

    private func unexpectedTokenizerDownload(_: URL) throws {
        XCTFail("A complete tokenizer should not need a download")
        throw URLError(.notConnectedToInternet)
    }

    private func makeCache() throws -> URL {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: cache) }
        return cache
    }

    private func writeModel(in cache: URL) throws -> URL {
        let folder = cache.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(variant)", isDirectory: true)
        for component in ["AudioEncoder", "MelSpectrogram", "TextDecoder"] {
            let model = folder.appendingPathComponent("\(component).mlmodelc")
            let weights = model.appendingPathComponent("weights")
            try FileManager.default.createDirectory(at: weights, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: model.appendingPathComponent("analytics"), withIntermediateDirectories: true)
            for path in ["coremldata.bin", "model.mil", "metadata.json", "weights/weight.bin", "analytics/coremldata.bin"] {
                try Data([1]).write(to: model.appendingPathComponent(path))
            }
            if component != "MelSpectrogram" { try Data([1]).write(to: model.appendingPathComponent("model.mlmodel")) }
        }
        let tokenizer = folder.appendingPathComponent("models/openai/whisper-small.en", isDirectory: true)
        try FileManager.default.createDirectory(at: tokenizer, withIntermediateDirectories: true)
        for name in ["config.json", "tokenizer.json", "tokenizer_config.json"] {
            try Data("{}".utf8).write(to: tokenizer.appendingPathComponent(name))
        }
        return folder
    }
}
