import AppKit
import AVFoundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController!
    private var hotkey: HotkeyManager!
    private var recorder: AudioRecorder!
    private var transcriber: Transcriber!
    private var paster: Paster!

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
        hotkey.onPress = { [weak self] in self?.toggleRecording() }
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

    private func toggleRecording() {
        guard modelReady, accessibilityGranted else {
            NSSound.beep()
            return
        }

        switch state {
        case .recording:
            finishRecording()
        case .idle, .noSpeech, .error:
            do {
                try recorder.start()
                setState(.recording)
            } catch {
                NSLog("splashaudio: couldn't start recording: \(error)")
                setState(.error("Recording failed — check Microphone permission"))
                NSSound.beep()
            }
        case .loading, .needsAccessibility, .transcribing:
            NSSound.beep()
        }
    }

    private func finishRecording() {
        guard let url = recorder.stop() else {
            setState(.error("Recording ended unexpectedly — try again"))
            NSSound.beep()
            return
        }
        setState(.transcribing)
        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                guard let text = try await transcriber.transcribe(audioURL: url) else {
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

    func applicationWillTerminate(_ notification: Notification) {
        if let url = recorder?.stop() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func requestMicrophonePermission() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
    }
}
