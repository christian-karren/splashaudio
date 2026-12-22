import XCTest
@testable import splashaudio

final class ModelCacheTests: XCTestCase {
    private enum Failure: Error { case corrupt }
    private let variant = "openai_whisper-small.en"

    func testCompleteCachedModelDoesNotCallDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let resolved = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
            XCTFail("Cached model should not need a download")
            throw URLError(.notConnectedToInternet)
        }, load: { $0 })
        XCTAssertEqual(resolved.path, folder.path)
    }

    func testIncompleteCachedModelUsesDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin"))
        let downloaded = cache.appendingPathComponent("downloaded")
        let resolved = try await Transcriber.loadModel(variant: variant, cache: cache, download: { downloaded }, load: { $0 })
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
        }, load: { try Data(contentsOf: $0.appendingPathComponent("TextDecoder.mlmodelc/model.mil")) })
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
        })
        XCTAssertEqual(loaded, Data([1]))
    }

    func testCorruptCachedModelIsRestoredIfRedownloadFails() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        do {
            _ = try await Transcriber.loadModel(variant: variant, cache: cache, download: {
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                throw URLError(.notConnectedToInternet)
            }, load: { _ in throw Failure.corrupt })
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
            }, load: { $0 })
            XCTFail("A missing model should not resolve while offline")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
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
        return folder
    }
}
