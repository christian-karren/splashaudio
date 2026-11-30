import Foundation

enum DictationAudio {
    static let sampleRate = 16_000

    static func decodingRange(in samples: [Float]) -> Range<Int>? {
        let frameSize = sampleRate / 50
        let minimumActiveSamples = 3 * frameSize
        let minimumMeanSquare: Float = 0.000_001 // −60 dBFS RMS
        let edgePadding = 6 * frameSize
        var firstActiveSample: Int?
        var endOfLastActiveFrame = 0
        var activeSamples = 0

        for start in stride(from: 0, to: samples.count, by: frameSize) {
            let end = min(start + frameSize, samples.count)
            let meanSquare = samples[start..<end].reduce(Float.zero) { $0 + $1 * $1 }
                / Float(end - start)
            if meanSquare >= minimumMeanSquare {
                if firstActiveSample == nil { firstActiveSample = start }
                endOfLastActiveFrame = end
                activeSamples += end - start
            }
        }

        guard activeSamples >= minimumActiveSamples, let firstActiveSample else { return nil }
        return max(0, firstActiveSample - edgePadding)..<min(samples.count, endOfLastActiveFrame + edgePadding)
    }

    static func transcript(from chunks: [String]) -> String? {
        let text = chunks
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}
