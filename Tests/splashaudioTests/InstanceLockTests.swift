import XCTest
@testable import splashaudio

final class InstanceLockTests: XCTestCase {
    func testLockRejectsSecondClaimUntilOwnerExits() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }

        do {
            let owner = try XCTUnwrap(try InstanceLock.acquire(at: file))
            try withExtendedLifetime(owner) {
                XCTAssertNil(try InstanceLock.acquire(at: file))
            }
        }

        XCTAssertNotNil(try InstanceLock.acquire(at: file))
    }
}
