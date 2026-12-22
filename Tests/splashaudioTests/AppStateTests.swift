import XCTest
@testable import splashaudio

final class AppStateTests: XCTestCase {
    func testModelProgressDistinguishesDownloadFromLoading() {
        XCTAssertEqual(Transcriber.ModelProgress(downloadFraction: 0.423).title, "Downloading model — 42%")
        XCTAssertEqual(Transcriber.ModelProgress(downloadFraction: 1.01).title, "Downloading model — 100%")
        XCTAssertEqual(Transcriber.ModelProgress.loading.title, "Loading model…")
    }

    func testDictationRequiresBothPermissionsAndARegisteredShortcut() {
        let cases: [(Bool, Bool, Bool, AppState)] = [
            (true, false, true, .needsMicrophone),
            (false, true, true, .needsAccessibility),
            (true, true, false, .hotkeyUnavailable),
            (true, true, true, .idle),
        ]
        for (accessibility, microphone, hotkey, expected) in cases {
            let state = AppState.idle.resolvingSetup(
                accessibilityGranted: accessibility,
                microphoneGranted: microphone,
                hotkeyRegistered: hotkey
            )
            XCTAssertEqual(state, expected)
            XCTAssertEqual(state.canStartRecording, expected == .idle)
        }
    }

    func testSetupWarningsDoNotHideModelProgressOrFailure() {
        for original in [AppState.loading("Preparing model…"), .modelFailed("Network unavailable"), .recording, .transcribing] {
            let state = original.resolvingSetup(
                accessibilityGranted: false,
                microphoneGranted: false,
                hotkeyRegistered: false
            )
            XCTAssertEqual(state, original)
            XCTAssertEqual(state.modelFailureDetail, original.modelFailureDetail)
            XCTAssertFalse(state.canStartRecording)
        }
    }
}
