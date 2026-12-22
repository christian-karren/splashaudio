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
    private var state: AppState = .loading("Preparing model…")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBar = StatusBarController()
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onOpenAccessibilitySettings = { Self.openAccessibilitySettings() }
        statusBar.onOpenMicrophoneSettings = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
        statusBar.onRetryModel = { [weak self] in
            guard let self, self.state == .modelFailed else { return }
            self.loadModel()
        }

        recorder = AudioRecorder()
        transcriber = Transcriber()
        paster = Paster()

        hotkey = HotkeyManager()
        hotkey.onPress = { [weak self] time in
            guard let self else { return }
            self.refreshPermissions()
            let action = self.dictationHotkey.press(at: time, canStart: self.presentedState.canStartRecording)
            self.handleHotkey(action)
        }
        hotkey.onRelease = { [weak self] time in
            guard let self else { return }
            let action = self.dictationHotkey.release(at: time)
            self.handleHotkey(action)
        }
        hotkeyRegistered = hotkey.register()

        refreshPermissions()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.refreshPermissions() }
        }
        Task { [weak self] in
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            self?.promptForAccessibility()
            self?.refreshPermissions()
        }
        loadModel()
    }

    private func loadModel() {
        setState(.loading("Preparing model — first launch may take a few minutes"))
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.transcriber.loadModel()
                self.setState(.idle)
            } catch {
                self.setState(.modelFailed)
                NSLog("splashaudio: model load failed: \(error)")
            }
        }
    }

    private func setState(_ state: AppState) {
        self.state = state
        refreshState()
    }

    private func refreshState() {
        statusBar.setState(
            presentedState,
            showAccessibilitySettings: !accessibilityGranted,
            showMicrophoneSettings: !microphoneGranted
        )
    }

    private var presentedState: AppState {
        state.resolvingSetup(
            accessibilityGranted: accessibilityGranted,
            microphoneGranted: microphoneGranted,
            hotkeyRegistered: hotkeyRegistered
        )
    }

    private func promptForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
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
