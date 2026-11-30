import Foundation
import XCTest
@testable import splashaudio

final class DictationAudioTests: XCTestCase {
    func testSkipsEmptyAndNearlySilentRecordings() {
        XCTAssertNil(DictationAudio.decodingRange(in: []))
        XCTAssertNil(DictationAudio.decodingRange(in: [Float](repeating: 0, count: 16_000)))
        let nearSilence = (0..<16_000).map { $0.isMultiple(of: 2) ? Float(0.000_1) : -0.000_1 }
        XCTAssertNil(DictationAudio.decodingRange(in: nearSilence))
    }

    func testSkipsIsolatedClick() {
        var samples = [Float](repeating: 0, count: 16_000)
        samples[5_000] = 1
        XCTAssertNil(DictationAudio.decodingRange(in: samples))
    }

    func testKeepsBriefQuietAudioEvenWithLeadingSilence() {
        let quietTone = (0..<1_280).map { sample in
            Float(sin(2 * Double.pi * 200 * Double(sample) / 16_000)) * 0.003
        }
        let samples = [Float](repeating: 0, count: 16_000) + quietTone
        XCTAssertEqual(DictationAudio.decodingRange(in: samples), 14_080..<17_280)
    }

    func testTrimsBothEdgesButKeepsThePauseBetweenWords() {
        let edge = [Float](repeating: 0, count: 16_000)
        let word = [Float](repeating: 0.01, count: 1_600)
        let pause = [Float](repeating: 0, count: 8_000)
        let samples = edge + word + pause + word + edge
        XCTAssertEqual(DictationAudio.decodingRange(in: samples), 14_080..<29_120)
    }

    func testClampsPaddingToTheRecordingBounds() {
        let samples = [Float](repeating: 0.01, count: 1_001)
        XCTAssertEqual(DictationAudio.decodingRange(in: samples), samples.indices)
    }

    func testDoesNotPasteEmptyDecodeResults() {
        XCTAssertNil(DictationAudio.transcript(from: []))
        XCTAssertNil(DictationAudio.transcript(from: ["\n  ", "\t"]))
    }

    func testJoinsOnlyNonemptyChunksInOrder() {
        let output = DictationAudio.transcript(from: ["  Hello.\n", " ", "World!  "])
        XCTAssertEqual(output, "Hello. World!")
    }
}
