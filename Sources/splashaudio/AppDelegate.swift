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

    private var modelReady = false
    private var accessibilityGranted = false
    private var state: AppState = .loading("Loading model…")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBar = StatusBarController()
        statusBar.onQuit = { NSApp.terminate(nil) }
        statusBar.onOpenAccessibilitySettings = { Self.openAccessibilitySettings() }

        recorder = AudioRecorder()
        transcriber = Transcriber()
        paster = Paster()

        hotkey = HotkeyManager()
        hotkey.onPress = { [weak self] time in
            guard let self else { return }
            let action = self.dictationHotkey.press(at: time, canStart: self.canStartRecording)
            self.handleHotkey(action)
        }
        hotkey.onRelease = { [weak self] time in
            guard let self else { return }
            let action = self.dictationHotkey.release(at: time)
            self.handleHotkey(action)
        }
        hotkey.register()

        requestMicrophonePermission()
        checkAccessibility()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.transcriber.loadModel()
                self.modelReady = true
                self.setState(.idle)
            } catch {
                self.setState(.error("Model failed to load"))
                NSLog("splashaudio: model load failed: \(error)")
            }
        }
    }

    private func setState(_ state: AppState) {
        self.state = state
        refreshState()
    }

    private func refreshState() {
        statusBar.setState(accessibilityGranted ? state : .needsAccessibility)
    }

    private var accessibilityTimer: Timer?

    private func checkAccessibility() {
        // Prompt the user the FIRST time only. Re-prompting steals focus from
        // System Settings and prevents them from finishing the toggle.
        let opts = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(opts)
        refreshState()

        if !accessibilityGranted {
            // Silent poll — AXIsProcessTrusted() does not prompt.
            accessibilityTimer?.invalidate()
            accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                guard self != nil else { timer.invalidate(); return }
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.accessibilityGranted = true
                    self.refreshState()
                    self.accessibilityTimer = nil
                }
            }
        }
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    private var canStartRecording: Bool {
        guard modelReady, accessibilityGranted else { return false }
        switch state {
        case .idle, .noSpeech, .error: return true
        case .loading, .needsAccessibility, .transcribing, .recording: return false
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
        streamingTask?.cancel()
        if let url = recorder?.stop()?.audioURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func requestMicrophonePermission() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
    }
}
