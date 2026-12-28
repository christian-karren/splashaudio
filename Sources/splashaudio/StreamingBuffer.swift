import Foundation

final class StreamingBuffer: @unchecked Sendable {
    enum Failure: Error {
        case conversionFailed
    }

    private let lock = NSLock()
    private var samples: [Float] = []
    private var finished = false
    private var failed = false

    func append(_ chunk: [Float]) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !failed else { return }
        samples.append(contentsOf: chunk)
    }

    func recordedSamples() throws -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        guard !failed else { throw Failure.conversionFailed }
        return samples
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        finished = true
    }

    func fail() {
        lock.lock()
        defer { lock.unlock() }
        failed = true
        samples.removeAll()
    }
}
