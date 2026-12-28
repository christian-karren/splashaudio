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
        XCTAssertTrue(loading.canTryDictation)

        let modelReady = OnboardingProgress(
            state: .idle, microphoneStatus: .authorized, accessibilityGranted: false,
            hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertEqual(modelReady.model, .complete)
        XCTAssertTrue(modelReady.canTryDictation)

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
        XCTAssertTrue(blocked.trialComplete)
        XCTAssertTrue(blocked.canTryDictation)
        XCTAssertTrue(blocked.trialDetail.hasPrefix(AppState.hotkeyUnavailable.title))
    }

    func testKeySetupRoutesLocallyWithoutAccessibilityAndNeverFallsThroughToPaste() {
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: true, microphoneGranted: true, accessibilityGranted: false, externalTarget: nil
        ), .available(.setup))
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: true, microphoneGranted: true, accessibilityGranted: true, externalTarget: 42
        ), .available(.setup))
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: false, microphoneGranted: true, accessibilityGranted: true, externalTarget: 42
        ), .available(.external(42)))
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: false, microphoneGranted: true, accessibilityGranted: false, externalTarget: 42
        ), .blocked("Allow Accessibility in Splash Audio Setup to dictate into other apps."))
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: false, microphoneGranted: true, accessibilityGranted: true, externalTarget: nil
        ), .blocked("Open Splash Audio Setup to practice, or focus another app to dictate there."))
        XCTAssertEqual(AppState.idle.dictationStart(
            setupIsKey: true, microphoneGranted: false, accessibilityGranted: true, externalTarget: 42
        ), .blocked("Allow Microphone access in Splash Audio Setup to record."))
        for state in [AppState.modelFailed("Offline"), .recording, .transcribing] {
            XCTAssertEqual(state.dictationStart(
                setupIsKey: true, microphoneGranted: true, accessibilityGranted: true, externalTarget: 42
            ), .blocked(state.title))
        }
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

    func testClosingSetupDiscardsOnlyActivePractice() {
        for state in [AppState.recording, .transcribing] {
            XCTAssertTrue(state.discardsOnSetupClose(destination: .setup))
            XCTAssertFalse(state.discardsOnSetupClose(destination: .external(42)))
            XCTAssertFalse(state.discardsOnSetupClose(destination: nil))
        }
        XCTAssertFalse(AppState.idle.discardsOnSetupClose(destination: .setup))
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

    func testRecordingIsAllowedWhileTheModelLoads() {
        let loading = AppState.loading("Downloading model — 42%")
        func start(_ state: AppState, model: AppState?, microphone: Bool = true) -> DictationStart {
            state.dictationStart(
                modelState: model, setupIsKey: false, microphoneGranted: microphone,
                accessibilityGranted: true, externalTarget: 42
            )
        }
        XCTAssertEqual(start(.idle, model: loading), .available(.external(42)))
        XCTAssertEqual(start(.error("Paste failed"), model: loading), .available(.external(42)))
        XCTAssertFalse(start(.idle, model: loading, microphone: false).canStart)
        XCTAssertEqual(start(.idle, model: .modelFailed("Offline")), .blocked(AppState.modelFailed("Offline").title))
        XCTAssertEqual(start(.transcribing, model: loading), .blocked(AppState.transcribing.title))
        XCTAssertEqual(start(.recording, model: loading), .blocked(AppState.recording.title))
    }

    func testPendingRecordingShowsModelProgressAndFailure() {
        let loading = AppState.loading("Loading model…")
        let failed = AppState.modelFailed("Offline")
        XCTAssertEqual(AppState.recording.presented(whileModelIs: loading), .recording)
        XCTAssertEqual(AppState.transcribing.presented(whileModelIs: loading), loading)
        XCTAssertEqual(AppState.transcribing.presented(whileModelIs: failed), failed)
        XCTAssertEqual(AppState.transcribing.presented(whileModelIs: nil), .transcribing)

        var progress = OnboardingProgress(
            state: .transcribing, modelState: failed, microphoneStatus: .authorized,
            accessibilityGranted: true, hotkeyRegistered: true, hasTriedDictation: false
        )
        XCTAssertEqual(progress.model, .failed("Offline"))
        XCTAssertFalse(progress.canTryDictation)
        progress.modelState = loading
        XCTAssertFalse(progress.canTryDictation)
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
