import Foundation

final class StreamingBuffer: @unchecked Sendable {
    struct Snapshot {
        let start: Int
        let samples: [Float]
        let finished: Bool

        var end: Int { start + samples.count }
    }

    enum Failure: Error {
        case conversionFailed
    }

    private let lock = NSLock()
    private var start = 0
    private var samples: [Float] = []
    private var finished = false
    private var failed = false

    func append(_ chunk: [Float]) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !failed else { return }
        samples.append(contentsOf: chunk)
    }

    func snapshot() throws -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        guard !failed else { throw Failure.conversionFailed }
        return Snapshot(start: start, samples: samples, finished: finished)
    }

    func discard(through end: Int) {
        lock.lock()
        defer { lock.unlock() }
        let count = min(max(0, end - start), samples.count)
        samples.removeFirst(count)
        start += count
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
