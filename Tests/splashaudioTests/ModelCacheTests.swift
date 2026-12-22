import XCTest
@testable import splashaudio

final class ModelCacheTests: XCTestCase {
    private let variant = "openai_whisper-small.en"

    func testCompleteCachedModelDoesNotCallDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        let resolved = try await Transcriber.resolveModelFolder(variant: variant, cache: cache) {
            XCTFail("Cached model should not need a download")
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertEqual(resolved.path, folder.path)
    }

    func testIncompleteCachedModelUsesDownloader() async throws {
        let cache = try makeCache()
        let folder = try writeModel(in: cache)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("TextDecoder.mlmodelc/weights/weight.bin"))
        let downloaded = cache.appendingPathComponent("downloaded")
        let resolved = try await Transcriber.resolveModelFolder(variant: variant, cache: cache) { downloaded }
        XCTAssertEqual(resolved, downloaded)
    }

    func testMissingModelPropagatesDownloadFailure() async throws {
        let cache = try makeCache()
        do {
            _ = try await Transcriber.resolveModelFolder(variant: variant, cache: cache) {
                throw URLError(.notConnectedToInternet)
            }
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
            try Data([1]).write(to: model.appendingPathComponent("coremldata.bin"))
            try Data([1]).write(to: weights.appendingPathComponent("weight.bin"))
        }
        return folder
    }
}
