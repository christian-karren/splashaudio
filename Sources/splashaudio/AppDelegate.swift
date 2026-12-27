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
    private var recordingDestination: DictationDestination?
    private var finishingRecording: Task<Void, Never>?
    /// Backups of recordings still being transcribed; quitting doesn't wait for their cleanup.
    var pendingBackups: Set<URL> = []
    private var clipboardRestoreID: UUID?
    private var practiceTranscript: String?
    private var practiceDetail: String?

    private var accessibilityGranted = false
    private var accessibilityRecovery = AccessibilityRecovery()
    private var showAccessibilityRecovery = false
    private var resettingAccessibility = false
    private var microphoneStatus: AVAuthorizationStatus = .notDetermined
    private var microphoneGranted: Bool { microphoneStatus == .authorized }
    private var hotkeyRegistration = HotkeyRegistration()
    private var hasTriedDictation = UserDefaults.standard.bool(forKey: "HasPracticedDictation")
    private var permissionTimer: Timer?
    private var setupWindow: SetupWindowController?
    private var shortcutRecorder: ShortcutRecorderWindowController?
    private let listeningIndicator = ListeningIndicator()
    private var state: AppState = .idle
    /// Loading or failure of the speech model; nil once it is ready.
    private var modelState: AppState? = .loading("Preparing model…")
    private var appState: AppState { state.presented(whileModelIs: modelState) }
    private let installation = AppInstallation(
        source: Bundle.main.bundleURL,
        applicationsDirectory: URL(fileURLWithPath: "/Applications", isDirectory: true)
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchedAtLogin = LoginItem.launchedApp(with: NSAppleEventManager.shared().currentAppleEvent)
        Task {
            do {
                try await installation.trashPreviousAppOnLaunch(terminate: Self.terminatePreviousApp)
            } catch {
                NSLog("splashaudio: couldn't move the previous app to Trash: \(error)")
            }
            finishLaunching(launchedAtLogin: launchedAtLogin)
        }
    }

    private func finishLaunching(launchedAtLogin: Bool) {
        guard claimPrimaryInstance() else { return }

        statusBar = StatusBarController()
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onShowSetup = { [weak self] in self?.showSetup() }
        statusBar.onOpenAccessibilitySettings = { [weak self] in self?.openAccessibilitySettings() }
        statusBar.onOpenMicrophoneSettings = { [weak self] in self?.requestMicrophoneAccess() }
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
                setupIsKey: self.setupWindow?.window?.isKeyWindow == true,
                microphoneGranted: self.microphoneGranted,
                accessibilityGranted: self.accessibilityGranted,
                externalTarget: Paster.externalPasteTarget
            )
            switch self.dictationHotkey.press(at: time, canStart: start.canStart) {
            case .start:
                if case .available(let destination) = start { self.startRecording(to: destination) }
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
        if launchedAtLogin && accessibilityGranted && microphoneGranted {
            NSApp.setActivationPolicy(.accessory)
        } else {
            showSetup()
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.state != .recording {
                    self.hotkey.checkForMissingRelease { time, isDown in
                        self.dictationHotkey.recoverIdleMissingRelease(at: time, shortcutIsDown: isDown)
                    }
                }
                self.refreshPermissions()
                if !self.hotkeyRegistration.isRegistered {
                    self.retryHotkeyRegistration(reportFailure: false)
                }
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
        showSetup()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard statusBar != nil else { return }
        accessibilityRecovery.returnedToSetup()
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

    private func showSetup() {
        if setupWindow == nil {
            let controller = SetupWindowController(offersInstall: installation.canOfferInstall)
            controller.onOpenAccessibilitySettings = { [weak self] in self?.openAccessibilitySettings() }
            controller.onResetAccessibility = { [weak self] in self?.resetAccessibility() }
            controller.onOpenMicrophoneSettings = { [weak self] in self?.requestMicrophoneAccess() }
            controller.onRetryModel = { [weak self] in self?.retryModel() }
            controller.onRetryHotkey = { [weak self] in self?.retryHotkeyRegistration() }
            controller.onTogglePractice = { [weak self] in self?.togglePractice() }
            controller.onInstall = { [weak self] in self?.installInApplications() }
            controller.onClose = { [weak self] in
                self?.discardPractice()
                NSApp.setActivationPolicy(.accessory)
            }
            setupWindow = controller
        }
        refreshState()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        DispatchQueue.main.async { [weak self] in
            guard let controller = self?.setupWindow else { return }
            NSApp.activate()
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            controller.window?.orderFrontRegardless()
        }
    }

    private func installInApplications() {
        guard let window = setupWindow?.window else { return }
        let alert = NSAlert()
        alert.messageText = installation.replacesExistingApp
            ? "Replace the older copy in Applications?" : "Copy Talkbot to Applications?"
        alert.informativeText = "Talkbot will reopen from Applications. The copy you opened will not be deleted."
        alert.addButton(withTitle: installation.replacesExistingApp ? "Replace" : "Copy")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            do {
                try self.installation.install()
                try self.installation.reopenWhenCurrentAppExits()
                NSApp.terminate(nil)
            } catch {
                let failure = NSAlert(error: error)
                failure.beginSheetModal(for: window)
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
            if hotkeyRegistration.isRegistered {
                chosen.save()
            } else {
                hotkey.shortcut = previous
                retryHotkeyRegistration()
                statusBar.showDictationNotice("\(chosen.label) is in use by another app — keeping \(previous.label).")
            }
        }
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
        setModelState(.loading("Checking model files…"))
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
        listeningIndicator.setVisible(state == .recording)
        hotkey?.setCancelKeyEnabled(state == .recording)
        refreshState()
    }

    private func refreshState() {
        let presentedState = presentedState
        statusBar.setState(
            presentedState,
            showAccessibilitySettings: !accessibilityGranted,
            showMicrophoneSettings: !microphoneGranted
        )
        setupWindow?.setProgress(OnboardingProgress(
            state: state,
            modelState: modelState,
            microphoneStatus: microphoneStatus,
            accessibilityGranted: accessibilityGranted,
            hotkeyRegistered: hotkeyRegistration.isRegistered,
            hasTriedDictation: hasTriedDictation
        ), practiceRecording: state == .recording && recordingDestination == .setup,
            practiceTranscript: practiceTranscript, practiceDetail: practiceDetail)
        setupWindow?.setAccessibilityRecovery(
            canReset: showAccessibilityRecovery, isResetting: resettingAccessibility
        )
    }

    private var presentedState: AppState {
        appState.resolvingSetup(
            accessibilityGranted: accessibilityGranted,
            microphoneGranted: microphoneGranted,
            hotkeyRegistered: hotkeyRegistration.isRegistered
        )
    }

    private func refreshPermissions() {
        let accessibility = AXIsProcessTrusted()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        if accessibility { accessibilityRecovery.clear() }
        let canReset = !accessibility && accessibilityRecovery.canReset()
        guard accessibilityGranted != accessibility || microphoneStatus != microphone
                || showAccessibilityRecovery != canReset else { return }
        showAccessibilityRecovery = canReset
        accessibilityGranted = accessibility
        microphoneStatus = microphone
        refreshState()
    }

    private func openAccessibilitySettings() {
        accessibilityRecovery.openedSettings()
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
        refreshPermissions()
        refreshState()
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
        } else if let window = setupWindow?.window {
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

    private func togglePractice() {
        refreshPermissions()
        if state == .recording && recordingDestination == .setup {
            finishRecording()
        } else if state.canStartRecording && appState.acceptsDictation && microphoneGranted {
            dictationHotkey.startedWithButton()
            startRecording(to: .setup)
        }
    }

    private func startRecording(to destination: DictationDestination) {
        clipboardRestoreID = nil
        if destination == .setup {
            practiceTranscript = nil
            practiceDetail = nil
        }
        do {
            recordedAudio = try recorder.start()
            recordingDestination = destination
            setState(.recording)
            if case .external(let target) = destination { FocusedElement.prepare(target) }
            if recorder.replacedChosenMicrophone {
                statusBar.showDictationNotice("Your chosen microphone isn’t available — using the system default.")
            }
        } catch {
            let reason = "Couldn’t start recording: \(error.localizedDescription)"
            NSLog("splashaudio: \(reason)")
            reportDictationResult(.error(reason), destination: destination)
            statusBar.showDictationNotice(reason)
        }
    }

    private func cancelRecording() {
        guard state == .recording, let destination = recordingDestination else { return }
        recordedAudio = nil
        if let url = recorder.stop()?.audioURL { try? FileManager.default.removeItem(at: url) }
        if destination == .setup { practiceDetail = nil }
        reportDictationResult(.idle, destination: destination)
        statusBar.showDictationNotice("Dictation cancelled")
    }

    private func finishRecording() {
        guard state == .recording, let destination = recordingDestination else { return }
        dictationHotkey.recordingEnded()
        let recordedAudio = self.recordedAudio
        self.recordedAudio = nil
        guard let recording = recorder.stop() else {
            reportDictationResult(.error("Recording ended unexpectedly — try again"), destination: destination)
            return
        }
        if destination == .setup { practiceDetail = "Transcribing…" }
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
                    reportDictationResult(.noSpeech, destination: destination)
                    return
                }
                statusBar.lastDictation = text
                switch destination {
                case .setup:
                    practiceTranscript = text
                    practiceDetail = nil
                    hasTriedDictation = true
                    UserDefaults.standard.set(true, forKey: "HasPracticedDictation")
                    reportDictationResult(.idle, destination: destination)
                case .external(let target):
                    let restoreID = UUID()
                    let dispatched = await paster.deliver(text, to: target) {
                        self.clipboardRestoreID = restoreID
                    }
                    guard !Task.isCancelled else { return }
                    if dispatched {
                        if clipboardRestoreID == restoreID {
                            reportDictationResult(.idle, destination: destination)
                        }
                    } else {
                        refreshPermissions()
                        let reason = accessibilityGranted
                            ? "Couldn’t paste — your dictation is on the clipboard"
                            : "Accessibility permission is required — your dictation is on the clipboard"
                        reportDictationResult(.error(reason), destination: destination)
                        statusBar.showDictationNotice(reason)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                NSLog("splashaudio: transcription failed: \(error)")
                reportDictationResult(.error("Transcription failed — try again"), destination: destination)
            }
        }
    }

    private func reportDictationResult(_ result: AppState, destination: DictationDestination) {
        clipboardRestoreID = nil
        dictationHotkey.recordingEnded()
        recordingDestination = nil
        finishingRecording = nil
        if destination == .setup && result != .idle {
            practiceDetail = result == .noSpeech ? "No speech detected — try again." : result.title
        }
        setState(result)
    }

    private func discardPractice() {
        guard state.discardsOnSetupClose(destination: recordingDestination) else { return }
        recordedAudio = nil
        finishingRecording?.cancel()
        if let url = recorder.stop()?.audioURL { try? FileManager.default.removeItem(at: url) }
        practiceDetail = nil
        reportDictationResult(.idle, destination: .setup)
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
