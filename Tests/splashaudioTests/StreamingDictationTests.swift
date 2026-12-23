import XCTest
import WhisperKit
@testable import splashaudio

final class StreamingDictationTests: XCTestCase {
    func testWarmUpRequiresEncoderAndDecoderInference() {
        XCTAssertThrowsError(try DictationModel.checkWarmUp([TranscriptionTimings()]))
        XCTAssertThrowsError(try DictationModel.checkWarmUp([TranscriptionTimings(totalEncodingRuns: 1)]))
        XCTAssertNoThrow(try DictationModel.checkWarmUp([
            TranscriptionTimings(totalEncodingRuns: 1, totalDecodingLoops: 1)
        ]))
    }

    func testDecodeBudgetScalesWithAudioAndRetainsRoomForTheStreamingPrefix() {
        let rate = DictationAudio.sampleRate
        XCTAssertEqual(DictationModel.decodeTokenLimit(sampleCount: rate, prefixCount: 0), 64)
        XCTAssertEqual(DictationModel.decodeTokenLimit(sampleCount: 4 * rate, prefixCount: 12), 92)
        XCTAssertEqual(DictationModel.decodeTokenLimit(sampleCount: 60 * rate, prefixCount: 0), Constants.maxTokenContext - 2)
        XCTAssertLessThan(DictationModel.decodeTokenLimit(sampleCount: rate, prefixCount: 500), 500)
    }

    func testAnyWindowReachingTheDecodeLimitRejectsThePartialResult() throws {
        let budget = DecodeBudget()
        budget.observe(tokenCount: 64, limit: 64)
        XCTAssertNoThrow(try budget.check())
        budget.observe(tokenCount: 66, limit: 64)
        budget.observe(tokenCount: 10, limit: 64)
        XCTAssertThrowsError(try budget.check()) { error in
            guard case Transcriber.Failure.decodeLimitReached = error else { return XCTFail("\(error)") }
        }
    }

    func testEndTokenOnLastAllowedStepDoesNotTriggerBackup() throws {
        for limit in [64, DictationModel.maxDecodeTokenLimit] {
            let budget = DecodeBudget()
            budget.observe(tokenCount: limit + 1, limit: limit)
            XCTAssertNoThrow(try budget.check())
            budget.observe(tokenCount: limit + 2, limit: limit)
            XCTAssertThrowsError(try budget.check())
        }
    }

    func testBackupRetriesCappedAudioInSmallerPiecesInOrder() async throws {
        let head = [Float](repeating: 1, count: DictationAudio.sampleRate)
        let tail = [Float](repeating: 2, count: DictationAudio.sampleRate)
        let decoded = try await DictationModel.decodeBackup(head + tail) { samples in
            if samples.count > head.count { throw Transcriber.Failure.decodeLimitReached }
            return [samples[0]]
        }
        XCTAssertEqual(decoded, [1, 2])
    }

    func testStablePrefixIsCommittedAndTailCanBeRevised() {
        var transcript = StreamingTranscript()
        transcript.update(
            segments: [.init(end: 16_000, text: " One."), .init(end: 24_000, text: " Too.")],
            decodedThrough: 28_000, capturedThrough: 28_000, final: false
        )
        XCTAssertEqual(transcript.confirmedThrough, 16_000)
        XCTAssertEqual(transcript.decodedThrough, 28_000)
        XCTAssertEqual(transcript.text, "One. Too.")

        transcript.update(
            segments: [.init(end: 16_000, text: " One."), .init(end: 27_000, text: " Two.")],
            decodedThrough: 29_000, capturedThrough: 29_000, final: true
        )
        XCTAssertEqual(transcript.confirmedThrough, 27_000)
        XCTAssertEqual(transcript.text, "One. Two.")
    }

    func testRecentAndEmptySegmentsAreNotCommitted() {
        var transcript = StreamingTranscript()
        transcript.update(
            segments: [
                .init(end: 4_000, text: "  "),
                .init(end: 10_000, text: "First."),
                .init(end: 12_000, text: "Second."),
            ],
            decodedThrough: 16_000, capturedThrough: 16_000, final: false
        )
        XCTAssertEqual(transcript.confirmedThrough, 0)
        XCTAssertEqual(transcript.text, "First. Second.")
    }

    func testSingleSegmentStaysProvisionalAndSilentFinalTailKeepsConfirmedText() {
        var transcript = StreamingTranscript()
        transcript.update(
            segments: [.init(end: 8_000, text: "Yes.")],
            decodedThrough: 16_000, capturedThrough: 16_000, final: false
        )
        XCTAssertEqual(transcript.confirmedThrough, 0)
        transcript.update(
            segments: [.init(end: 8_000, text: "Yes."), .init(end: 14_000, text: "Noise.")],
            decodedThrough: 17_000, capturedThrough: 17_000, final: false
        )
        transcript.update(segments: [], decodedThrough: 20_000, capturedThrough: 20_000, final: true)
        XCTAssertEqual(transcript.text, "Yes.")
    }

    func testBufferKeepsNewAudioWhenDiscardingAnEarlierSnapshot() throws {
        let buffer = StreamingBuffer()
        buffer.append([1, 2])
        let first = try buffer.snapshot()
        buffer.append([3, 4])
        buffer.discard(through: first.end)
        buffer.finish()
        buffer.append([5])

        XCTAssertEqual(first.samples, [1, 2])
        XCTAssertFalse(first.finished)
        let final = try buffer.snapshot()
        XCTAssertEqual(final.start, 2)
        XCTAssertEqual(final.samples, [3, 4])
        XCTAssertEqual(final.end, 4)
        XCTAssertTrue(final.finished)
    }

    func testBufferFailureIsVisibleAtRelease() {
        let buffer = StreamingBuffer()
        buffer.append([1])
        buffer.fail()
        buffer.finish()
        XCTAssertThrowsError(try buffer.snapshot())
    }

    func testRepeatedWordHypothesesCommitWithinOneSegmentAndRetainAnOverlap() {
        var transcript = StreamingTranscript()
        let words = [" We", " need", " to", " leave", " right", " now."].enumerated().map { index, text in
            StreamingTranscript.Word(start: index * 4_000, end: index * 4_000 + 3_000, text: text, tokens: [index])
        }
        transcript.update(words: words, decodedThrough: 28_000, capturedThrough: 28_000)
        XCTAssertEqual(transcript.confirmedThrough, 0)

        transcript.update(words: words, decodedThrough: 30_000, capturedThrough: 30_000)
        XCTAssertEqual(transcript.confirmedThrough, 11_200)
        XCTAssertEqual(transcript.prefixTokens, [3, 4])
        XCTAssertEqual(transcript.text, "We need to leave right now.")

        transcript.update(
            segments: [.init(end: 33_000, text: "leave right away.")],
            decodedThrough: 34_000, capturedThrough: 34_000, final: true
        )
        XCTAssertEqual(transcript.text, "We need to leave right away.")
    }

    func testLiveChunksMatchBatchOnReferenceAudio() async throws {
        guard let path = ProcessInfo.processInfo.environment["SPLASHAUDIO_TEST_AUDIO"] else {
            throw XCTSkip("Set SPLASHAUDIO_TEST_AUDIO to run the model-backed regression")
        }
        let url = URL(fileURLWithPath: path)
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
        let transcriber = Transcriber()
        try await transcriber.loadModel()
        let model = try await transcriber.currentModel()

        let buffer = StreamingBuffer()
        let stream = Task { try await model.transcribeStream(buffer) }
        defer { stream.cancel() }
        let chunkSize = DictationAudio.sampleRate / 5
        for start in stride(from: 0, to: samples.count, by: chunkSize) {
            try await Task.sleep(nanoseconds: 200_000_000)
            buffer.append(Array(samples[start..<min(start + chunkSize, samples.count)]))
        }

        let clock = ContinuousClock()
        let release = clock.now
        buffer.finish()
        let streamed = try await stream.value
        let streamingLatency = release.duration(to: clock.now)
        let batchStart = clock.now
        let batchText = try await model.transcribe(audioURL: url)
        let batchLatency = batchStart.duration(to: clock.now)
        let tailSeconds = Double(streamed.lastDecodeSamples) / Double(DictationAudio.sampleRate)
        let fullSeconds = Double(samples.count) / Double(DictationAudio.sampleRate)
        print("Reference clip: release to text \(streamingLatency); batch \(batchLatency); last decode audio \(tailSeconds)s / \(fullSeconds)s")
        XCTAssertNotNil(batchText)
        XCTAssertEqual(streamed.text, batchText)
        XCTAssertGreaterThan(streamed.lastDecodeSamples, 0)
        XCTAssertLessThan(streamed.lastDecodeSamples, samples.count / 3)
    }

    func testLongBacklogDoesNotRepeatTheStreamingOverlap() async throws {
        guard let path = ProcessInfo.processInfo.environment["SPLASHAUDIO_TEST_AUDIO"],
              URL(fileURLWithPath: path).lastPathComponent == "jfk.wav" else {
            throw XCTSkip("Set SPLASHAUDIO_TEST_AUDIO to WhisperKit's jfk.wav")
        }
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
        let rate = DictationAudio.sampleRate
        let liveSamples = 10 * rate
        let chunkSize = rate / 5
        let transcriber = Transcriber()
        try await transcriber.loadModel()
        let model = try await transcriber.currentModel()

        let buffer = StreamingBuffer()
        let stream = Task { try await model.transcribeStream(buffer) }
        defer { stream.cancel() }
        for start in stride(from: 0, to: liveSamples, by: chunkSize) {
            try await Task.sleep(nanoseconds: 200_000_000)
            buffer.append(Array(samples[start..<(start + chunkSize)]))
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while try buffer.snapshot().start < 8 * rate, clock.now < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThanOrEqual(try buffer.snapshot().start, 8 * rate)
        buffer.append(Array(samples.dropFirst(liveSamples)) + Array(
            repeating: Array(samples.prefix(8 * rate)), count: 5
        ).flatMap { $0 })
        buffer.finish()

        let result = try await stream.value
        let text = try XCTUnwrap(result.text)
        XCTAssertGreaterThan(result.lastDecodeSamples, 30 * rate)
        XCTAssertEqual(text.lowercased().components(separatedBy: "ask what").count - 1, 1, text)
    }
}
