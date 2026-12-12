struct StreamingTranscript {
    struct Segment {
        let end: Int
        let text: String
    }

    struct Word {
        let start: Int
        let end: Int
        let text: String
        let tokens: [Int]
    }

    private static let confirmationLookahead = DictationAudio.sampleRate / 2
    private static let openingAgreementWords = 5
    private static let overlapWordCount = 2
    private var confirmed: [String] = []
    private var provisional: String?
    private var previousWords: [Word] = []
    private var overlapWords: [Word] = []
    private(set) var confirmedThrough = 0
    private(set) var decodedThrough = 0

    var prefixTokens: [Int] { overlapWords.flatMap(\.tokens) }

    var text: String? {
        DictationAudio.transcript(from: confirmed + [provisional].compactMap { $0 })
    }

    mutating func update(words: [Word], decodedThrough end: Int, capturedThrough: Int) {
        decodedThrough = end
        let stable = zip(previousWords, words).prefix { previous, current in
            previous.text == current.text &&
                abs(previous.start - current.start) <= Self.confirmationLookahead &&
                current.end <= min(end, capturedThrough - Self.confirmationLookahead)
        }
        var committedCount = 0
        // Keep an agreed phrase in the next audio window to bridge the cut.
        let minimumAgreement = overlapWords.isEmpty ? Self.openingAgreementWords : Self.overlapWordCount + 1
        if stable.count >= minimumAgreement {
            let anchors = stable.suffix(Self.overlapWordCount).map { $0.1 }
            let anchor = anchors[0]
            let nextStart = max(0, anchor.start - DictationAudio.sampleRate / 20)
            if nextStart > confirmedThrough && anchors.allSatisfy({ !$0.tokens.isEmpty }) {
                committedCount = stable.count - anchors.count
                confirmed.append(words.prefix(committedCount).map(\.text).joined())
                overlapWords = anchors
                confirmedThrough = nextStart
            }
        }
        previousWords = Array(words.dropFirst(committedCount))
        provisional = previousWords.map(\.text).joined()
    }

    mutating func update(
        segments: [Segment], decodedThrough end: Int, capturedThrough: Int, final: Bool
    ) {
        decodedThrough = end
        if !overlapWords.isEmpty {
            provisional = DictationAudio.transcript(from: segments.map(\.text))
                ?? overlapWords.map(\.text).joined()
            return
        }
        previousWords = []
        let tail = segments.filter {
            $0.end > confirmedThrough && DictationAudio.transcript(from: [$0.text]) != nil
        }
        let ready = final ? tail[...] : tail.dropLast().prefix {
            $0.end <= end && $0.end <= capturedThrough - Self.confirmationLookahead
        }
        confirmed.append(contentsOf: ready.map(\.text))
        confirmedThrough = max(confirmedThrough, ready.last?.end ?? 0)
        provisional = DictationAudio.transcript(from: tail.dropFirst(ready.count).map(\.text))
    }
}
