import Foundation
import XCTest
@testable import splashaudio

final class DictationAudioTests: XCTestCase {
    func testSkipsEmptyAndNearlySilentRecordings() {
        XCTAssertFalse(DictationAudio.hasSignal([]))
        XCTAssertFalse(DictationAudio.hasSignal([Float](repeating: 0, count: 16_000)))
        let nearSilence = (0..<16_000).map { $0.isMultiple(of: 2) ? Float(0.000_1) : -0.000_1 }
        XCTAssertFalse(DictationAudio.hasSignal(nearSilence))
    }

    func testSkipsIsolatedClick() {
        var samples = [Float](repeating: 0, count: 16_000)
        samples[5_000] = 1
        XCTAssertFalse(DictationAudio.hasSignal(samples))
    }

    func testKeepsBriefQuietAudioEvenWithLeadingSilence() {
        let quietTone = (0..<1_280).map { sample in
            Float(sin(2 * Double.pi * 200 * Double(sample) / 16_000)) * 0.003
        }
        let samples = [Float](repeating: 0, count: 16_000) + quietTone
        XCTAssertTrue(DictationAudio.hasSignal(samples))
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
