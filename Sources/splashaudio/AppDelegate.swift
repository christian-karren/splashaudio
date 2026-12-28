import AppKit
import AVFoundation
import FluidAudio

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var instanceLock: InstanceLock?
    private var statusBar: StatusBarController!
    private var hotkey: HotkeyManager!
    private var recorder: AudioRecorder!
    private var transcriber: Transcriber!
    private var paster: Paster!
    private var recordedAudio: StreamingBuffer?
    private var dictationHotkey = DictationHotkey()
    private var recordingTarget: pid_t?
    private var finishingRecording: Task<Void, Never>?
    /// Backups of recordings still being transcribed; quitting doesn't wait for their cleanup.
    var pendingBackups: Set<URL> = []
    private var clipboardRestoreID: UUID?

    private var accessibilityGranted = false
    private var accessibilityRecovery = AccessibilityRecovery()
    private var showAccessibilityRecovery = false
    private var resettingAccessibility = false
    private var microphoneStatus: AVAuthorizationStatus = .notDetermined
    private var microphoneGranted: Bool { microphoneStatus == .authorized }
    private var hotkeyRegistration = HotkeyRegistration()
    private var permissionTimer: Timer?
    private var permissionsWindow: PermissionsWindowController?
    private var inputMonitoringGranted: Bool?
    private var permissionsGranted: Bool { microphoneGranted && accessibilityGranted && inputMonitoringGranted != false }
    private let shortcutTip = ShortcutTipPopover()
    private var wantsShortcutTip = false
    private static let hasSeenShortcutTipKey = "HasSeenShortcutTip"
    private var shortcutRecorder: ShortcutRecorderWindowController?
    private var state: AppState = .idle
    /// Loading or failure of the speech model; nil once it is ready.
    private var modelState: AppState? = .loading("Preparing model…")
    private var appState: AppState { state.presented(whileModelIs: modelState) }
    private let installation = AppInstallation(
        source: Bundle.main.bundleURL,
        applicationsDirectory: URL(fileURLWithPath: "/Applications", isDirectory: true)
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Task {
            do {
                try await installation.trashPreviousAppOnLaunch(terminate: Self.terminatePreviousApp)
            } catch {
                NSLog("splashaudio: couldn't move the previous app to Trash: \(error)")
            }
            finishLaunching()
        }
    }

    private func finishLaunching() {
        guard claimPrimaryInstance() else { return }
        Shortcut.migrateBuild20Default()

        statusBar = StatusBarController(showInstallInApplications: installation.canOfferInstall)
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onShowPermissions = { [weak self] in self?.showPermissions() }
        statusBar.onInstall = { [weak self] in self?.installInApplications() }
        statusBar.onRetryModel = { [weak self] in self?.retryModel() }
        statusBar.onCopyLastDictation = { [weak self] text in self?.paster.copy(text) }
        statusBar.onChangeShortcut = { [weak self] in self?.changeShortcut() }
        statusBar.onToggleLaunchAtLogin = { [weak self] in self?.toggleLaunchAtLogin() }

        recorder = AudioRecorder()
        transcriber = Transcriber()
        paster = Paster()

        hotkey = HotkeyManager()
        hotkey.onPress = { [weak self] time in
            guard let self else { return }
            self.refreshPermissions()
            let start = (self.clipboardRestoreID == nil ? self.state : .idle).dictationStart(
                modelState: self.modelState,
                microphoneGranted: self.microphoneGranted,
                accessibilityGranted: self.accessibilityGranted,
                externalTarget: Paster.externalPasteTarget
            )
            switch self.dictationHotkey.press(at: time, canStart: start.canStart) {
            case .start:
                if case .available(let target) = start { self.startRecording(to: target) }
            case .stop:
                self.finishRecording()
            case .unavailable:
                if self.state == .transcribing {
                    self.statusBar.showDictationNotice("Finishing the previous dictation — press the shortcut again when Ready.")
                } else if case .blocked(let reason) = start {
                    self.statusBar.showDictationNotice(reason)
                }
            case nil:
                break
            }
        }
        hotkey.onRelease = { [weak self] time in
            guard let self else { return }
            if self.dictationHotkey.release(at: time) == .stop {
                self.finishRecording()
            }
        }
        hotkey.onCancel = { [weak self] in self?.cancelRecording() }
        retryHotkeyRegistration()

        refreshPermissions()
        loadModel()
        presentOnboarding()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.state != .recording || !self.dictationHotkey.holdToTalkEnabled {
                    self.hotkey.checkForMissingRelease { time, isDown in
                        self.dictationHotkey.recoverMissingRelease(at: time, shortcutIsDown: isDown)
                    }
                }
                self.refreshPermissions()
                if !self.hotkeyRegistration.isRegistered {
                    self.retryHotkeyRegistration(reportFailure: false)
                }
                self.showShortcutTipIfPossible()
            }
        }
    }

    private static func terminatePreviousApp(at url: URL, identifier: String) async -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
        for app in running {
            app.terminate()
        }

        let deadline = ContinuousClock.now + .seconds(5)
        while running.contains(where: { !$0.isTerminated }) {
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return false }
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard statusBar != nil else { return false }
        refreshPermissions()
        retryHotkeyRegistration(reportFailure: false)
        presentOnboarding(reopened: true)
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard statusBar != nil else { return }
        accessibilityRecovery.returnedToTalkbot()
        refreshPermissions()
        retryHotkeyRegistration(reportFailure: false)
    }

    private func retryHotkeyRegistration(reportFailure: Bool = true) {
        guard shortcutRecorder == nil, let hotkey, hotkeyRegistration.attempt({ hotkey.register(reportFailure: reportFailure) }) else { return }
        refreshState()
    }

    private func claimPrimaryInstance() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return true }
        do {
            instanceLock = try InstanceLock.acquire(identifier: identifier)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Talkbot couldn’t start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return false
        }

        let current = NSRunningApplication.current
        var otherInstances = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            $0 != current && !$0.isTerminated
        }
        if instanceLock != nil {
            otherInstances = otherInstances.filter {
                guard Self.launchedBefore($0, current), let url = $0.bundleURL,
                      let version = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                      let build = Int(version) else { return false }
                return build < 6
            }
            if otherInstances.isEmpty { return true }
        }
        let running = otherInstances.min(by: Self.launchedBefore)
        instanceLock = nil
        DispatchQueue.main.async {
            guard let running else {
                NSApp.terminate(nil)
                return
            }
            running.activate()
            if let url = running.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                    if let error { NSLog("splashaudio: couldn't reopen the running application: \(error)") }
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            } else {
                NSApp.terminate(nil)
            }
        }
        return false
    }

    private static func launchedBefore(_ lhs: NSRunningApplication, _ rhs: NSRunningApplication) -> Bool {
        if let earlier = lhs.launchDate, let later = rhs.launchDate, earlier != later {
            return earlier < later
        }
        return lhs.processIdentifier < rhs.processIdentifier
    }

    private func presentOnboarding(reopened: Bool = false) {
        switch OnboardingPresentation(
            permissionsGranted: permissionsGranted,
            hasSeenTip: UserDefaults.standard.bool(forKey: Self.hasSeenShortcutTipKey),
            reopened: reopened
        ) {
        case .permissions: showPermissions()
        case .shortcutTip:
            wantsShortcutTip = true
            showShortcutTipIfPossible()
        case .none: break
        }
    }

    private func showShortcutTipIfPossible() {
        guard wantsShortcutTip, permissionsGranted, hotkeyRegistration.isRegistered,
              modelState?.modelFailureDetail == nil, let anchor = statusBar.item.button,
              shortcutTip.show(anchoredTo: anchor, isModelReady: modelState == nil) else { return }
        wantsShortcutTip = false
        UserDefaults.standard.set(true, forKey: Self.hasSeenShortcutTipKey)
    }

    private func showPermissions() {
        guard !permissionsGranted else { return }
        if permissionsWindow == nil {
            let controller = PermissionsWindowController(offersInstall: installation.canOfferInstall)
            controller.onOpenAccessibility = { [weak self] in self?.openAccessibilitySettings() }
            controller.onResetAccessibility = { [weak self] in self?.resetAccessibility() }
            controller.onGrantMicrophone = { [weak self] in self?.requestMicrophoneAccess() }
            controller.onGrantInputMonitoring = { [weak self] in self?.requestInputMonitoringAccess() }
            controller.onInstall = { [weak self] in self?.installInApplications() }
            controller.onClose = { NSApp.setActivationPolicy(.accessory) }
            permissionsWindow = controller
        }
        refreshState()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.permissionsGranted, let controller = self.permissionsWindow else { return }
            NSApp.activate()
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            controller.window?.orderFrontRegardless()
        }
    }

    private func installInApplications() {
        guard installation.canOfferInstall else { return }
        let alert = NSAlert()
        alert.messageText = installation.replacesExistingApp
            ? "Replace the older copy in Applications?" : "Copy Talkbot to Applications?"
        alert.informativeText = "Talkbot will reopen from Applications. The copy you opened will not be deleted."
        alert.addButton(withTitle: installation.replacesExistingApp ? "Replace" : "Copy")
        alert.addButton(withTitle: "Cancel")
        if let window = permissionsWindow?.window, window.isVisible {
            alert.beginSheetModal(for: window) { [weak self] response in
                self?.completeInstall(response)
            }
        } else {
            NSApp.activate()
            completeInstall(alert.runModal())
        }
    }

    private func completeInstall(_ response: NSApplication.ModalResponse) {
        guard response == .alertFirstButtonReturn else { return }
        do {
            try installation.install()
            try installation.reopenWhenCurrentAppExits()
            NSApp.terminate(nil)
        } catch {
            let failure = NSAlert(error: error)
            if let window = permissionsWindow?.window, window.isVisible {
                failure.beginSheetModal(for: window)
            } else {
                NSApp.activate()
                failure.runModal()
            }
        }
    }

    private func changeShortcut() {
        if let shortcutRecorder {
            NSApp.activate()
            shortcutRecorder.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard state != .recording else {
            statusBar.showDictationNotice("Finish or cancel this dictation before changing the shortcut.")
            return
        }
        hotkey.unregister()
        let previous = hotkey.shortcut
        let controller = ShortcutRecorderWindowController(current: previous) { [weak self] chosen in
            self?.finishChangingShortcut(to: chosen, from: previous)
        }
        shortcutRecorder = controller
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func finishChangingShortcut(to chosen: Shortcut?, from previous: Shortcut) {
        shortcutRecorder = nil
        hotkey.shortcut = chosen ?? previous
        hotkeyRegistration = HotkeyRegistration()
        retryHotkeyRegistration(reportFailure: chosen != nil)
        if let chosen {
            if hotkeyRegistration.isRegistered || (chosen.isSoloOption && !CGPreflightListenEventAccess()) {
                chosen.save()
            } else {
                hotkey.shortcut = previous
                retryHotkeyRegistration()
                statusBar.showDictationNotice("\(chosen.label) is in use by another app — keeping \(previous.label).")
            }
        }
        refreshPermissions()
        if chosen?.isSoloOption == true && inputMonitoringGranted == false { showPermissions() }
        refreshState()
    }

    private func toggleLaunchAtLogin() {
        do {
            try LoginItem.toggle()
        } catch {
            NSLog("splashaudio: couldn't change launch at login: \(error)")
            statusBar.showDictationNotice("Couldn’t change Launch at Login: \(error.localizedDescription)")
        }
    }

    private func retryModel() {
        guard modelState?.modelFailureDetail != nil else { return }
        loadModel()
    }

    private func loadModel() {
        setModelState(.loading("Loading model…"))
        Task { [weak self] in
            guard let self else { return }
            let (updates, continuation) = AsyncStream<Transcriber.ModelProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let load = Task {
                defer { continuation.finish() }
                try await self.transcriber.loadModel { progress in
                    continuation.yield(progress)
                }
            }
            for await progress in updates {
                let next = AppState.loading(progress.title)
                if self.modelState != next { self.setModelState(next) }
            }
            do {
                try await load.value
                self.setModelState(nil)
            } catch {
                self.setModelState(.modelFailed(error.localizedDescription))
                NSLog("splashaudio: model load failed: \(error)")
            }
        }
    }

    private func setModelState(_ modelState: AppState?) {
        self.modelState = modelState
        refreshState()
    }

    private func setState(_ state: AppState) {
        self.state = state
        hotkey?.setCancelKeyEnabled(state == .recording)
        refreshState()
    }

    private func refreshState() {
        let presentedState = presentedState
        statusBar.setState(
            presentedState,
            needsPermissions: !permissionsGranted
        )
        permissionsWindow?.update(
            microphoneStatus: microphoneStatus,
            accessibilityGranted: accessibilityGranted,
            inputMonitoringGranted: inputMonitoringGranted,
            canReset: showAccessibilityRecovery, isResetting: resettingAccessibility
        )
        if modelState?.modelFailureDetail != nil {
            shortcutTip.close()
        } else {
            shortcutTip.update(isModelReady: modelState == nil)
        }
        showShortcutTipIfPossible()
    }

    private var presentedState: AppState {
        appState.resolvingAvailability(
            accessibilityGranted: accessibilityGranted,
            microphoneGranted: microphoneGranted,
            inputMonitoringGranted: inputMonitoringGranted != false,
            hotkeyRegistered: hotkeyRegistration.isRegistered
        )
    }

    private func refreshPermissions() {
        let accessibility = AXIsProcessTrusted()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let inputMonitoring = hotkey?.shortcut.isSoloOption == true ? CGPreflightListenEventAccess() : nil
        if accessibility { accessibilityRecovery.clear() }
        let canReset = !accessibility && accessibilityRecovery.canReset()
        guard accessibilityGranted != accessibility || microphoneStatus != microphone
                || inputMonitoringGranted != inputMonitoring
                || showAccessibilityRecovery != canReset else { return }
        let previouslyGranted = permissionsGranted
        showAccessibilityRecovery = canReset
        accessibilityGranted = accessibility
        microphoneStatus = microphone
        inputMonitoringGranted = inputMonitoring
        if permissionsGranted && !previouslyGranted, let controller = permissionsWindow {
            controller.close()
            permissionsWindow = nil
            NSApp.setActivationPolicy(.accessory)
            wantsShortcutTip = true
        } else if !permissionsGranted {
            shortcutTip.close()
        }
        refreshState()
    }

    private func openAccessibilitySettings() {
        accessibilityRecovery.openedSettings()
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
        refreshPermissions()
        refreshState()
    }

    private func requestInputMonitoringAccess() {
        if !CGRequestListenEventAccess() {
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }

    private func resetAccessibility() {
        refreshPermissions()
        guard !accessibilityGranted, showAccessibilityRecovery, !resettingAccessibility,
              let identifier = Bundle.main.bundleIdentifier else { return }
        resettingAccessibility = true
        refreshState()
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", identifier]
        reset.terminationHandler = { [weak self] process in
            let success = process.terminationReason == .exit && process.terminationStatus == 0
            Task { @MainActor [weak self] in self?.finishAccessibilityReset(success: success) }
        }
        do {
            try reset.run()
        } catch {
            finishAccessibilityReset(success: false)
        }
    }

    private func finishAccessibilityReset(success: Bool) {
        resettingAccessibility = false
        if success {
            accessibilityRecovery.clear()
            let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(prompt as CFDictionary)
            openAccessibilitySettings()
        } else if let window = permissionsWindow?.window {
            refreshState()
            let alert = NSAlert()
            alert.messageText = "Couldn’t reset Talkbot’s permission"
            alert.informativeText = "In Accessibility settings, remove the old Talkbot entry with −, then add the copy in Applications with + and turn it on."
            alert.beginSheetModal(for: window)
        }
    }

    private func requestMicrophoneAccess() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task { [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                self?.refreshPermissions()
            }
        } else {
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
            NSWorkspace.shared.open(url)
        }
    }

    private func startRecording(to target: pid_t) {
        clipboardRestoreID = nil
        do {
            recordedAudio = try recorder.start()
            recordingTarget = target
            setState(.recording)
            FocusedElement.prepare(target)
            if recorder.replacedChosenMicrophone {
                statusBar.showDictationNotice("Your chosen microphone isn’t available — using the system default.")
            }
        } catch {
            let reason = "Couldn’t start recording: \(error.localizedDescription)"
            NSLog("splashaudio: \(reason)")
            reportDictationResult(.error(reason))
            statusBar.showDictationNotice(reason)
        }
    }

    private func cancelRecording() {
        guard state == .recording else { return }
        recordedAudio = nil
        if let url = recorder.stop()?.audioURL { try? FileManager.default.removeItem(at: url) }
        reportDictationResult(.idle)
        statusBar.showDictationNotice("Dictation cancelled")
    }

    private func finishRecording() {
        guard state == .recording, let target = recordingTarget else { return }
        dictationHotkey.recordingEnded()
        let recordedAudio = self.recordedAudio
        self.recordedAudio = nil
        guard let recording = recorder.stop() else {
            reportDictationResult(.error("Recording ended unexpectedly — try again"))
            return
        }
        setState(.transcribing)
        let waitsForModel = modelState != nil
        if waitsForModel {
            statusBar.showDictationNotice("Recording saved — it will be transcribed when the speech model is ready.")
        }
        if let url = recording.audioURL { pendingBackups.insert(url) }
        finishingRecording = Task {
            defer {
                if let url = recording.audioURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingBackups.remove(url)
                }
            }
            do {
                let model = try await transcriber.readyModel()
                let text = try await finalText(from: recordedAudio, backup: recording.audioURL, model: model)
                guard !Task.isCancelled else { return }
                guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    reportDictationResult(.noSpeech)
                    return
                }
                statusBar.lastDictation = text
                let restoreID = UUID()
                let dispatched = await paster.deliver(text, to: target) {
                    self.clipboardRestoreID = restoreID
                }
                guard !Task.isCancelled else { return }
                if dispatched {
                    if clipboardRestoreID == restoreID {
                        reportDictationResult(.idle)
                    }
                } else {
                    refreshPermissions()
                    let reason = accessibilityGranted
                        ? "Couldn’t paste — your dictation is on the clipboard"
                        : "Accessibility permission is required — your dictation is on the clipboard"
                    reportDictationResult(.error(reason))
                    statusBar.showDictationNotice(reason)
                }
            } catch {
                guard !Task.isCancelled else { return }
                NSLog("splashaudio: transcription failed: \(error)")
                reportDictationResult(.error("Transcription failed — try again"))
            }
        }
    }

    private func reportDictationResult(_ result: AppState) {
        clipboardRestoreID = nil
        dictationHotkey.recordingEnded()
        recordingTarget = nil
        finishingRecording = nil
        setState(result)
    }

    private func finalText(from recorded: StreamingBuffer?, backup: URL?, model: DictationModel) async throws -> String? {
        if let recorded {
            do {
                return try await model.transcribe(recorded.recordedSamples())
            } catch {
                try Task.checkCancellation()
                guard backup != nil else { throw error }
                NSLog("splashaudio: transcription failed, decoding backup: \(error)")
            }
        }
        try Task.checkCancellation()
        guard let backup else { return nil }
        return try await model.transcribe(AudioConverter().resampleAudioFile(backup))
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        finishingRecording?.cancel()
        pendingBackups.forEach { try? FileManager.default.removeItem(at: $0) }
        paster?.prepareToQuit()
        if let url = recorder?.stop()?.audioURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
