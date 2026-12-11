struct StreamingTranscript {
    struct Segment {
        let end: Int
        let text: String
    }

    private static let confirmationLookahead = DictationAudio.sampleRate / 2
    private var confirmed: [String] = []
    private var provisional: String?
    private(set) var confirmedThrough = 0
    private(set) var decodedThrough = 0

    var text: String? {
        DictationAudio.transcript(from: confirmed + [provisional].compactMap { $0 })
    }

    mutating func update(
        segments: [Segment], decodedThrough end: Int, capturedThrough: Int, final: Bool
    ) {
        decodedThrough = end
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
