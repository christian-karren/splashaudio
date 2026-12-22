import XCTest
@testable import splashaudio

final class AppStateTests: XCTestCase {
    func testOnboardingShowsModelProgressIndependentlyOfPermissionSteps() {
        let loading = OnboardingProgress(
            state: .loading("Downloading model — 42%"),
            microphoneStatus: .authorized, accessibilityGranted: false,
            hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertTrue(loading.microphoneGranted)
        XCTAssertFalse(loading.accessibilityGranted)
        XCTAssertEqual(loading.model, .loading("Downloading model — 42%"))
        XCTAssertFalse(loading.canTryDictation)

        let modelReady = OnboardingProgress(
            state: .idle, microphoneStatus: .authorized, accessibilityGranted: false,
            hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertEqual(modelReady.model, .complete)
        XCTAssertFalse(modelReady.canTryDictation)

        let ready = OnboardingProgress(
            state: .idle, microphoneStatus: .authorized, accessibilityGranted: true,
            hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertTrue(ready.canTryDictation)

        let failed = OnboardingProgress(
            state: .modelFailed("Offline"), microphoneStatus: .authorized, accessibilityGranted: true,
            hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertEqual(failed.model, .failed("Offline"))
        XCTAssertFalse(failed.canTryDictation)
    }

    func testOnboardingShowsShortcutConflictAfterSuccessfulTrial() {
        let blocked = OnboardingProgress(
            state: .idle, microphoneStatus: .authorized, accessibilityGranted: true,
            hotkeyRegistered: false, hasTriedDictation: true
        )
        XCTAssertFalse(blocked.trialComplete)
        XCTAssertFalse(blocked.canTryDictation)
        XCTAssertEqual(blocked.trialDetail, AppState.hotkeyUnavailable.title)
    }

    func testMenuBarAppearanceKeepsWarningsOnTheSplashGlyph() {
        for state in [AppState.modelFailed("Offline"), .needsAccessibility, .needsMicrophone, .hotkeyUnavailable, .error("Paste failed")] {
            XCTAssertEqual(state.menuBarAppearance, .warning)
        }
        XCTAssertEqual(AppState.idle.menuBarAppearance, .ready)
        XCTAssertEqual(AppState.noSpeech.menuBarAppearance, .ready)
        XCTAssertEqual(AppState.loading("Starting").menuBarAppearance, .loading)
        XCTAssertEqual(AppState.recording.menuBarAppearance, .recording)
        XCTAssertEqual(AppState.transcribing.menuBarAppearance, .transcribing)
    }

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
