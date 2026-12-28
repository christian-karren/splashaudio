import AppKit
import XCTest
@testable import splashaudio

final class AppStateTests: XCTestCase {
    func testOnboardingOffersPermissionsBeforeTheTipAndDoesNotRepeatItOnNormalLaunch() {
        XCTAssertEqual(OnboardingPresentation(permissionsGranted: false, hasSeenTip: false), .permissions)
        XCTAssertEqual(OnboardingPresentation(permissionsGranted: false, hasSeenTip: true, reopened: true), .permissions)
        XCTAssertEqual(OnboardingPresentation(permissionsGranted: true, hasSeenTip: false), .shortcutTip)
        XCTAssertEqual(OnboardingPresentation(permissionsGranted: true, hasSeenTip: true), .none)
        XCTAssertEqual(OnboardingPresentation(permissionsGranted: true, hasSeenTip: true, reopened: true), .shortcutTip)
    }

    func testDictationRequiresAnExternalTargetAndBothPermissions() {
        XCTAssertEqual(AppState.idle.dictationStart(
            microphoneGranted: true, accessibilityGranted: true, externalTarget: 42
        ), .available(42))
        XCTAssertEqual(AppState.idle.dictationStart(
            microphoneGranted: true, accessibilityGranted: false, externalTarget: 42
        ), .blocked("Allow Accessibility in Talkbot Permissions to dictate into other apps."))
        XCTAssertEqual(AppState.idle.dictationStart(
            microphoneGranted: true, accessibilityGranted: true, externalTarget: nil
        ), .blocked("Focus a text field in another app to dictate there."))
        XCTAssertEqual(AppState.idle.dictationStart(
            microphoneGranted: false, accessibilityGranted: true, externalTarget: 42
        ), .blocked("Allow Microphone access in Talkbot Permissions to record."))
        for state in [AppState.modelFailed("Offline"), .recording, .transcribing] {
            XCTAssertEqual(state.dictationStart(
                microphoneGranted: true, accessibilityGranted: true, externalTarget: 42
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
        XCTAssertEqual(AppState.idle.resolvingAvailability(
            accessibilityGranted: true, microphoneGranted: true, hotkeyRegistered: registration.isRegistered
        ), .hotkeyUnavailable)

        shortcutAvailable = true
        XCTAssertTrue(registration.attempt(register))
        XCTAssertEqual(AppState.idle.resolvingAvailability(
            accessibilityGranted: true, microphoneGranted: true, hotkeyRegistered: registration.isRegistered
        ), .idle)
        XCTAssertFalse(registration.attempt(register))
        XCTAssertEqual(attempts, 2)
    }

    func testMenuBarAppearanceKeepsWarningsOnTheTalkbotGlyph() {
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
    func testMenuBarUsesTemplateMascotFromLaunchAndAddsSoundWaveWhenBusy() async throws {
        _ = NSApplication.shared
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
        func image(after state: AppState) async throws -> NSImage {
            statusBar.setState(state)
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            return try XCTUnwrap(statusBar.item.button?.image)
        }

        let loading = try await image(after: .loading("Starting"))
        let idle = try await image(after: .idle)
        let warning = try await image(after: .needsMicrophone)
        let recording = try await image(after: .recording)
        let transcribing = try await image(after: .transcribing)
        XCTAssertEqual(statusBar.item.length, NSStatusItem.variableLength)
        XCTAssertTrue(loading === idle)
        XCTAssertTrue(warning === idle)
        XCTAssertTrue(recording === transcribing)
        XCTAssertTrue(idle.isTemplate)
        XCTAssertTrue(recording.isTemplate)
        XCTAssertEqual(idle.size.height, 18)
        XCTAssertEqual(recording.size.height, 18)
        XCTAssertGreaterThan(recording.size.width, idle.size.width)
    }

    @MainActor
    func testWarningsKeepTheNativeMenuAndOfferRelevantActions() async throws {
        _ = NSApplication.shared
        let statusBar = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
        let menu = try XCTUnwrap(statusBar.item.menu)
        var openedPermissions = false
        var changedShortcut = false
        statusBar.onShowPermissions = { openedPermissions = true }
        statusBar.onChangeShortcut = { changedShortcut = true }

        func present(_ state: AppState, needsPermissions: Bool = false) async {
            statusBar.setState(state, needsPermissions: needsPermissions)
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            XCTAssertTrue(statusBar.item.menu === menu)
        }

        let permissions = try XCTUnwrap(menu.item(withTitle: "Permissions…"))
        let fixShortcut = try XCTUnwrap(menu.item(withTitle: "Fix Shortcut…"))
        let details = try XCTUnwrap(menu.item(withTitle: "Error Details…"))
        let retry = try XCTUnwrap(menu.item(withTitle: "Retry Model Load"))

        await present(.needsAccessibility, needsPermissions: true)
        XCTAssertTrue(menu.items.first === permissions)
        XCTAssertFalse(permissions.isHidden)
        XCTAssertTrue(fixShortcut.isHidden)
        menu.performActionForItem(at: menu.index(of: permissions))
        XCTAssertTrue(openedPermissions)

        await present(.hotkeyUnavailable)
        XCTAssertTrue(permissions.isHidden)
        XCTAssertFalse(fixShortcut.isHidden)
        menu.performActionForItem(at: menu.index(of: fixShortcut))
        XCTAssertTrue(changedShortcut)

        await present(.modelFailed("Missing model"), needsPermissions: true)
        XCTAssertFalse(details.isHidden)
        XCTAssertFalse(retry.isHidden)
        XCTAssertFalse(permissions.isHidden)

        await present(.idle)
        XCTAssertTrue(permissions.isHidden)
        XCTAssertTrue(fixShortcut.isHidden)
        XCTAssertTrue(details.isHidden)
        XCTAssertTrue(retry.isHidden)
    }

    @MainActor
    func testMenuOffersInstallEvenWhenPermissionsAreGranted() async throws {
        _ = NSApplication.shared
        for shouldOfferInstall in [true, false] {
            let statusBar = StatusBarController(showInstallInApplications: shouldOfferInstall)
            defer { NSStatusBar.system.removeStatusItem(statusBar.item) }
            var installRequested = false
            statusBar.onInstall = { installRequested = true }
            statusBar.setState(.idle, needsPermissions: false)
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }

            let menu = try XCTUnwrap(statusBar.item.menu)
            let permissions = try XCTUnwrap(menu.item(withTitle: "Permissions…"))
            let install = try XCTUnwrap(menu.item(withTitle: "Install in Applications…"))
            XCTAssertTrue(permissions.isHidden)
            XCTAssertEqual(install.isHidden, !shouldOfferInstall)
            if shouldOfferInstall {
                menu.performActionForItem(at: menu.index(of: install))
                XCTAssertTrue(installRequested)
            }
        }
    }

    @MainActor
    func testShortcutTipUpdatesReadinessAndTheDisplayedShortcut() {
        _ = NSApplication.shared
        let tip = TipContentController(target: NSApp, dismiss: #selector(NSApplication.terminate(_:)))
        func visibleLabels(in view: NSView) -> [String] {
            guard !view.isHidden else { return [] }
            if let field = view as? NSTextField { return [field.stringValue] }
            if let button = view as? NSButton { return [button.title] }
            return view.subviews.flatMap { visibleLabels(in: $0) }
        }

        tip.update(shortcut: .standard, isModelReady: false)
        let loading = visibleLabels(in: tip.view)
        XCTAssertTrue(loading.contains("Preparing Talkbot…"))
        XCTAssertFalse(loading.contains("Talkbot is ready"))
        XCTAssertTrue(loading.contains { $0.contains("Your words will appear") })
        XCTAssertEqual(loading.filter { $0 == "Option" }.count, 1)
        XCTAssertTrue(loading.contains("Tap again when you're done"))

        let chosen = Shortcut(keyCode: 96, modifiers: 0, key: "F5")
        tip.update(shortcut: chosen, isModelReady: true)
        let ready = visibleLabels(in: tip.view)
        XCTAssertTrue(ready.contains("Talkbot is ready"))
        XCTAssertFalse(ready.contains { $0.contains("Your words will appear") })
        XCTAssertFalse(ready.contains("Option"))
        XCTAssertEqual(ready, ["Talkbot is ready", "Tap", "F5", "to dictate", "Tap again when you're done", "Got it"])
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
            let state = AppState.idle.resolvingAvailability(
                accessibilityGranted: accessibility,
                microphoneGranted: microphone,
                hotkeyRegistered: hotkey
            )
            XCTAssertEqual(state, expected)
            XCTAssertEqual(state.canStartRecording, expected == .idle)
        }
    }

    func testMissingInputMonitoringExplainsWhyOptionIsUnavailable() {
        let state = AppState.idle.resolvingAvailability(
            accessibilityGranted: true, microphoneGranted: true, inputMonitoringGranted: false, hotkeyRegistered: false
        )
        XCTAssertEqual(state, .needsInputMonitoring)
        XCTAssertEqual(state.menuBarAppearance, .warning)
        XCTAssertTrue(state.title.contains("Input Monitoring"))
        XCTAssertFalse(state.canStartRecording)
    }

    func testRecordingIsAllowedWhileTheModelLoads() {
        let loading = AppState.loading("Downloading model — 42%")
        func start(_ state: AppState, model: AppState?, microphone: Bool = true) -> DictationStart {
            state.dictationStart(
                modelState: model, microphoneGranted: microphone,
                accessibilityGranted: true, externalTarget: 42
            )
        }
        XCTAssertEqual(start(.idle, model: loading), .available(42))
        XCTAssertEqual(start(.error("Paste failed"), model: loading), .available(42))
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

    }

    func testAvailabilityWarningsDoNotHideModelProgressOrFailure() {
        for original in [AppState.loading("Preparing model…"), .modelFailed("Network unavailable"), .recording, .transcribing] {
            let state = original.resolvingAvailability(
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
