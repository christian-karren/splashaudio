import AppKit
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

    func testRetryRestoresReadyAfterShortcutConflictWithoutRegisteringTwice() {
        var registration = HotkeyRegistration()
        var shortcutAvailable = false
        var attempts = 0
        func register() -> Bool {
            attempts += 1
            return shortcutAvailable
        }

        XCTAssertFalse(registration.attempt(register))
        XCTAssertEqual(AppState.idle.resolvingSetup(
            accessibilityGranted: true, microphoneGranted: true, hotkeyRegistered: registration.isRegistered
        ), .hotkeyUnavailable)

        shortcutAvailable = true
        XCTAssertTrue(registration.attempt(register))
        XCTAssertEqual(AppState.idle.resolvingSetup(
            accessibilityGranted: true, microphoneGranted: true, hotkeyRegistered: registration.isRegistered
        ), .idle)
        XCTAssertFalse(registration.attempt(register))
        XCTAssertEqual(attempts, 2)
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

    @MainActor
    func testWarningKeepsNativeMenuAttachedAndPutsSetupFirst() async throws {
        _ = NSApplication.shared
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
        let menu = try XCTUnwrap(statusBar.item.menu)
        var openedSetup = false
        statusBar.onShowSetup = { openedSetup = true }

        for (state, title) in [(AppState.needsAccessibility, "Finish Setup…"), (.hotkeyUnavailable, "Fix Shortcut…")] {
            statusBar.setState(state)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertTrue(statusBar.item.menu === menu)
            let first = try XCTUnwrap(menu.items.first)
            XCTAssertFalse(first.isHidden)
            XCTAssertEqual(first.title, title)
        }
        menu.performActionForItem(at: 0)
        XCTAssertTrue(openedSetup)

        statusBar.setState(.idle)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertTrue(statusBar.item.menu === menu)
        XCTAssertTrue(try XCTUnwrap(menu.items.first).isHidden)
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "Show Setup…")).isHidden)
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
