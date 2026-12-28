import AppKit
import FluidAudio
import XCTest
@testable import splashaudio

final class TranscriberTests: XCTestCase {
    func testRecordedSamplesStopGrowingOnceRecordingFinishes() throws {
        let buffer = StreamingBuffer()
        buffer.append([1, 2])
        buffer.append([3])
        buffer.finish()
        buffer.append([4])
        XCTAssertEqual(try buffer.recordedSamples(), [1, 2, 3])
    }

    func testFailedConversionSendsTheCallerToTheBackup() {
        let buffer = StreamingBuffer()
        buffer.append([1])
        buffer.fail()
        XCTAssertThrowsError(try buffer.recordedSamples())
    }

    func testProgressCountsTheDownloadFromZeroToAHundred() {
        func title(_ fraction: Double, files: Int = 6) -> String {
            let phase = DownloadPhase.downloading(completedFiles: 0, totalFiles: files)
            return Transcriber.ModelProgress(DownloadProgress(fractionCompleted: fraction, phase: phase)).title
        }
        XCTAssertEqual(title(0), "Downloading model — 0%")
        XCTAssertEqual(title(0.25), "Downloading model — 50%")
        XCTAssertEqual(title(0.5), "Downloading model — 100%")
        XCTAssertEqual(title(0.5, files: 0), "Loading model…")
    }

    func testWaitingForTheModelCanBeCancelled() async throws {
        let waiting = Task { try await Transcriber().readyModel() }
        try await Task.sleep(nanoseconds: 100_000_000)
        waiting.cancel()
        do {
            _ = try await waiting.value
            XCTFail("There is no model to return")
        } catch is CancellationError {}
    }

    func testPackagedAppUsesItsOwnModelsAndDevelopmentUsesApplicationSupport() {
        let app = URL(fileURLWithPath: "/Applications/Talkbot.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        let models = resources.appendingPathComponent("Models", isDirectory: true)
        XCTAssertEqual(Transcriber.ModelSource.current(bundleURL: app, resourceURL: resources), .bundled(models))
        XCTAssertEqual(Transcriber.ModelSource.current(bundleURL: app, resourceURL: nil), .bundled(models))
        let test = URL(fileURLWithPath: "/build/splashaudioPackageTests.xctest", isDirectory: true)
        XCTAssertEqual(Transcriber.ModelSource.current(bundleURL: test, resourceURL: nil), .applicationSupport)
    }

    func testMissingBundledModelsFailLocallyWithoutCreatingFilesOrReportingDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let transcriber = Transcriber()
        do {
            try await transcriber.loadModel(from: .bundled(directory)) { progress in
                XCTAssertEqual(progress.title, "Loading model…")
            }
            XCTFail("Missing bundled assets must not download a replacement")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @MainActor
    func testQuittingDeletesTheBackupOfAWaitingRecording() throws {
        let backup = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashaudio-test-\(UUID().uuidString).caf")
        try Data("audio".utf8).write(to: backup)
        let app = AppDelegate()
        app.pendingBackups = [backup]
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
    }

    func testSpeechRecordedBeforeTheModelLoadsIsTranscribed() async throws {
        guard let path = ProcessInfo.processInfo.environment["SPLASHAUDIO_TEST_AUDIO"] else {
            throw XCTSkip("Set SPLASHAUDIO_TEST_AUDIO to FluidAudio or WhisperKit's jfk.wav")
        }
        let sentence = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: path))
        let rate = DictationAudio.sampleRate
        let transcriber = Transcriber()
        let recording = StreamingBuffer()
        recording.append(sentence)
        recording.append([Float](repeating: 0, count: 4 * rate))
        recording.append(sentence)
        recording.finish()
        let waiting = Task {
            let model = try await transcriber.readyModel()
            let start = ContinuousClock.now
            let result = try await model.transcribe(recording.recordedSamples())
            print("Reference clip: release to text \(start.duration(to: .now))")
            return (model, result)
        }
        let bundledModels = ProcessInfo.processInfo.environment["SPLASHAUDIO_TEST_MODELS"]
        if let bundledModels {
            try await transcriber.loadModel(from: .bundled(URL(fileURLWithPath: bundledModels, isDirectory: true)))
        } else {
            try await transcriber.loadModel()
        }
        let (model, result) = try await waiting.value
        let text = try XCTUnwrap(result).lowercased()
        XCTAssertEqual(text.components(separatedBy: "ask what you can do").count - 1, 2, text)

        let silence = try await model.transcribe([Float](repeating: 0, count: 3 * rate))
        XCTAssertNil(silence)
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<(3 * rate)).map { _ in Float.random(in: -0.01...0.01, using: &generator) }
        let noiseText = try await model.transcribe(noise)
        XCTAssertNil(noiseText)
        let empty = try await model.transcribe([])
        XCTAssertNil(empty)
        _ = try await model.transcribe(Array(sentence[..<(rate / 10)]))

        // jfk.wav: speech that begins less than 150 ms before the keys are released.
        let clipped = [Float](repeating: 0, count: 8_192) + sentence[3_600..<5_999]
        let heard = try await model.containsSpeech(clipped)
        XCTAssertTrue(heard)
    }
}
