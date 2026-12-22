import AppKit
import AVFoundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController!
    private var hotkey: HotkeyManager!
    private var recorder: AudioRecorder!
    private var transcriber: Transcriber!
    private var paster: Paster!
    private var streamingTask: Task<String?, Error>?
    private var dictationHotkey = DictationHotkey()

    private var accessibilityGranted = false
    private var microphoneGranted = false
    private var hotkeyRegistered = false
    private var permissionTimer: Timer?
    private var setupWindow: SetupWindowController?
    private var state: AppState = .loading("Preparing model…")
    private let installation = AppInstallation(
        source: Bundle.main.bundleURL,
        applicationsDirectory: URL(fileURLWithPath: "/Applications", isDirectory: true)
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        if redirectToRunningInstance() { return }

        statusBar = StatusBarController()
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onShowSetup = { [weak self] in self?.showSetup() }
        statusBar.onOpenAccessibilitySettings = { Self.openAccessibilitySettings() }
        statusBar.onOpenMicrophoneSettings = { [weak self] in self?.requestMicrophoneAccess() }
        statusBar.onRetryModel = { [weak self] in self?.retryModel() }

        recorder = AudioRecorder()
        transcriber = Transcriber()
        paster = Paster()

        hotkey = HotkeyManager()
        hotkey.onPress = { [weak self] time in
            guard let self else { return }
            self.refreshPermissions()
            let canStart = self.presentedState.canStartRecording && Paster.hasExternalPasteTarget
            let action = self.dictationHotkey.press(at: time, canStart: canStart)
            self.handleHotkey(action)
        }
        hotkey.onRelease = { [weak self] time in
            guard let self else { return }
            let action = self.dictationHotkey.release(at: time)
            self.handleHotkey(action)
        }
        hotkeyRegistered = hotkey.register()

        refreshPermissions()
        loadModel()
        if installation.canOfferInstall || ProcessInfo.processInfo.arguments.contains("--show-setup")
            || !UserDefaults.standard.bool(forKey: "HasShownSetup") {
            DispatchQueue.main.async { [weak self] in
                self?.showSetup()
                UserDefaults.standard.set(true, forKey: "HasShownSetup")
            }
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPermissions() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSetup()
        return false
    }

    private func redirectToRunningInstance() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let current = NSRunningApplication.current
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first { app in
            guard app != current, !app.isTerminated else { return false }
            if let earlier = app.launchDate, let later = current.launchDate, earlier != later {
                return earlier < later
            }
            return app.processIdentifier < current.processIdentifier
        }
        guard let running, let url = running.bundleURL else { return false }
        running.activate()
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("splashaudio: couldn't reopen the running application: \(error)") }
        }
        NSApp.terminate(nil)
        return true
    }

    private func showSetup() {
        if setupWindow == nil {
            let controller = SetupWindowController(offersInstall: installation.canOfferInstall)
            controller.onOpenAccessibilitySettings = { Self.openAccessibilitySettings() }
            controller.onOpenMicrophoneSettings = { [weak self] in self?.requestMicrophoneAccess() }
            controller.onRetryModel = { [weak self] in self?.retryModel() }
            controller.onInstall = { [weak self] in self?.installInApplications() }
            controller.onClose = { NSApp.setActivationPolicy(.accessory) }
            setupWindow = controller
        }
        refreshState()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        setupWindow?.window?.orderFrontRegardless()
        setupWindow?.window?.makeKeyAndOrderFront(nil)
    }

    private func installInApplications() {
        guard let window = setupWindow?.window else { return }
        let alert = NSAlert()
        alert.messageText = installation.replacesExistingApp
            ? "Replace the older copy in Applications?" : "Copy Splash Audio to Applications?"
        alert.informativeText = "Splash Audio will reopen from Applications. The copy you opened will not be deleted."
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

    private func retryModel() {
        guard state.modelFailureDetail != nil else { return }
        loadModel()
    }

    private func loadModel() {
        setState(.loading("Checking model files…"))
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
                if self.state != next { self.setState(next) }
            }
            do {
                try await load.value
                self.setState(.idle)
            } catch {
                self.setState(.modelFailed(error.localizedDescription))
                NSLog("splashaudio: model load failed: \(error)")
            }
        }
    }

    private func setState(_ state: AppState) {
        self.state = state
        refreshState()
    }

    private func refreshState() {
        let presentedState = presentedState
        statusBar.setState(
            presentedState,
            showAccessibilitySettings: !accessibilityGranted,
            showMicrophoneSettings: !microphoneGranted
        )
        setupWindow?.setState(
            presentedState,
            accessibilityGranted: accessibilityGranted,
            microphoneGranted: microphoneGranted,
            hotkeyRegistered: hotkeyRegistered
        )
    }

    private var presentedState: AppState {
        state.resolvingSetup(
            accessibilityGranted: accessibilityGranted,
            microphoneGranted: microphoneGranted,
            hotkeyRegistered: hotkeyRegistered
        )
    }

    private func refreshPermissions() {
        let accessibility = AXIsProcessTrusted()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        guard accessibilityGranted != accessibility || microphoneGranted != microphone else { return }
        accessibilityGranted = accessibility
        microphoneGranted = microphone
        refreshState()
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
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

    private func handleHotkey(_ action: DictationHotkey.Action?) {
        switch action {
        case .stop:
            finishRecording()
        case .start:
            do {
                if let buffer = try recorder.start() {
                    let transcriber = self.transcriber!
                    streamingTask = Task { try await transcriber.transcribeStream(buffer).text }
                }
                setState(.recording)
            } catch {
                dictationHotkey.recordingFailed()
                NSLog("splashaudio: couldn't start recording: \(error)")
                setState(.error("Recording failed — check Microphone permission"))
                NSSound.beep()
            }
        case .unavailable:
            NSSound.beep()
        case nil:
            break
        }
    }

    private func finishRecording() {
        guard let recording = recorder.stop() else {
            setState(.error("Recording ended unexpectedly — try again"))
            NSSound.beep()
            return
        }
        let streamingTask = self.streamingTask
        self.streamingTask = nil
        setState(.transcribing)
        Task {
            defer {
                if let url = recording.audioURL { try? FileManager.default.removeItem(at: url) }
            }
            do {
                guard let text = try await finalText(from: streamingTask, backup: recording.audioURL) else {
                    setState(.noSpeech)
                    NSSound.beep()
                    return
                }
                if await paster.paste(text) {
                    setState(.idle)
                } else {
                    setState(.error("Couldn't paste transcription — try again"))
                    NSSound.beep()
                }
            } catch {
                NSLog("splashaudio: transcription failed: \(error)")
                setState(.error("Transcription failed — try again"))
                NSSound.beep()
            }
        }
    }

    private func finalText(from stream: Task<String?, Error>?, backup: URL?) async throws -> String? {
        if let stream {
            do {
                return try await stream.value
            } catch {
                guard backup != nil else { throw error }
                NSLog("splashaudio: streaming transcription failed, decoding backup: \(error)")
            }
        }
        guard let backup else { return nil }
        return try await transcriber.transcribe(audioURL: backup)
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        streamingTask?.cancel()
        if let url = recorder?.stop()?.audioURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
