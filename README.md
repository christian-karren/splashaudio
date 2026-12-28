# splashaudio

A free, local macOS dictation menu-bar app. Hold a global hotkey, speak, then release to paste your words at the cursor. Built on [FluidAudio](https://github.com/FluidInference/FluidAudio) so transcription runs on-device, with no API keys and no per-minute fees.

Designed to replace paid dictation tools for everyday use.

Open source under the MIT license — fork it, change it, ship it.

## Requirements

- macOS 14 (Sonoma) or later, on an Apple silicon or Intel Mac
- An internet connection on first launch to download the English speech model, and about 500 MB of disk space for it

## Install the private Mac build

1. Quit any running copy of Splash Audio. Open the downloaded **.dmg**, then drag `Splash Audio.app` onto its **Applications** shortcut. Replace the previous copy if prompted. Builds 1 and 2 were called `splashaudio.app`: remove that older copy from **Applications** so you don't open it by mistake. If you downloaded the **.zip** instead, unzipping is only the first step: move the extracted app to **Applications**. You can also use **Install in Applications…** in the setup window if you opened an extracted copy elsewhere.
2. In **Applications**, double-click `Splash Audio.app` (not the download). The private build is self-signed, not notarized. If macOS blocks it, check **System Settings → Privacy & Security** for **Open Anyway**. Use it only for a download you trust. If macOS blocks the download or installed app and doesn't offer **Open Anyway**, stop and contact the person who provided the build.
3. **Splash Audio Setup** opens when you launch the app. Grant Microphone and Accessibility access, wait for the local speech model, then try the shortcut in another app’s text field. The checkmarks update as you complete each step. Closing Setup leaves Splash Audio running in the menu bar. If the mic-and-waves icon shows a yellow dot, open its menu and choose **Finish Setup…** or **Fix Shortcut…**. Otherwise, choose **Show Setup…** from the menu or reopen the app from **Applications**.

## Build & install

Building the universal app from source requires Xcode; the private download doesn't.

```bash
git clone https://github.com/christian-karren/splashaudio.git
cd splashaudio
./build-app.sh
mv "Splash Audio.app" /Applications/
open "/Applications/Splash Audio.app"
```

The first build pulls FluidAudio from GitHub, then compiles in release mode. Subsequent builds reuse the files in `.build`.

To package a private build, use the same **Splash Audio Private Release** code-signing identity in the login keychain on the release Mac each time. In Keychain Access, select a self-signed **Code Signing** certificate (Certificate Assistant → Create a Certificate) if provisioning a new release Mac. Reuse the existing identity when moving between build machines; store its private key securely outside the repository. Use the certificate fingerprint shown by `security find-identity -p codesigning`:

```bash
SPLASHAUDIO_SIGNING_IDENTITY=<40-hex-fingerprint> ./build-app.sh
codesign -d -r- "Splash Audio.app"
```

The designated requirement should contain the bundle identifier and the certificate leaf, not a build-specific code hash. A new certificate or an upgrade from an older ad-hoc build may require granting permissions again. Unset the variable for local ad-hoc development builds. Test downloads with normal Gatekeeper settings; recipients should not install or trust a signing certificate.

To create the drag-to-Applications disk image after building, run `./make-dmg.sh /path/to/SplashAudio.dmg` from a macOS desktop session. If macOS asks to let your terminal control Finder, allow it so the script can save the window layout.

## One-time permissions

1. **Microphone**: Choose **Open Microphone Settings…** in the setup window or menu, then click **Allow** in the macOS prompt. If you previously declined, the same button opens System Settings, where you can enable **Splash Audio**.
2. **Accessibility** (required for Splash Audio to paste at the cursor): Choose **Open Accessibility Settings…** in the setup window or menu and enable **Splash Audio**. If it's missing, click `+` and add `/Applications/Splash Audio.app`.

If the switch is already on but Setup still shows Accessibility as missing, return to Setup and choose **Reset & Re-grant**. Setup checks automatically; it can’t read the switch itself. Reset clears only Splash Audio’s Accessibility entry. Add the copy in Applications and turn it on again. If macOS asks you to quit and reopen after a permission change, do so. If the menu says the shortcut is unavailable, free up the shortcut (**⌘⇧;** unless you changed it) in the app using it. Splash Audio retries automatically, or you can click **Try Again** in Setup.

## Usage

In Setup, hold **⌘⇧;** or click **Start Recording** to try dictation. Your transcript appears in Setup, without using Accessibility or pasting into another app.

- Hold **⌘⇧;** while speaking. The menu bar icon turns red and a **Listening** label appears near the bottom of the screen.
- Press **Esc** while recording to discard it. Nothing is pasted.
- Release the shortcut to finish transcription and paste at your cursor. Or quickly tap it (less than 0.3 seconds) to record hands-free, then press it again to stop.
- Wait for the menu bar to leave **Transcribing…** before starting another recording.
- If no speech is detected, nothing is pasted. The menu distinguishes no speech from a failed transcription.
- Works in any app — including terminal apps like Terminal and iTerm.
- A space follows each pasted dictation, so the next one doesn't run into it.
- If the paste can't be sent, or no text field is focused (detected in Chrome, Safari and Finder), your words stay on the clipboard. Not every app reports its focus, so if they were pasted somewhere unexpected or nowhere, choose **Copy Last Dictation** from the menu. It's kept only until you quit.

From the menu bar you can also:

- **Change Shortcut…**: use ⌃ or ⌥ with a key, ⌘⇧ with a key, or a function key.
- **Microphone**: follow the system default or pick a specific input. If the chosen one isn't available, the system default is used and you're told.
- **Launch at Login**: off until you turn it on.

On first launch Splash Audio downloads the English speech model (Parakeet TDT 0.6B v2, ~450 MB) to `~/Library/Application Support/Splash Audio/` and shows progress in Setup. You can record while it downloads or loads; the recording is kept and transcribed once the model is ready. If you have switched apps by then, the text is left on the clipboard. If the model can’t load, use **Error Details…** in Setup, then **Retry Model Setup**. Audio stays on your Mac.

## How it works

1. **Global hotkey** uses Carbon to receive press and release events regardless of which app is focused.
2. **Recording** streams 16 kHz mono samples from an `AVAudioEngine` microphone tap and saves a temporary backup. If live capture can't start, the app records to a file instead.
3. **Transcription** happens when you release. Silero voice detection skips recordings without speech, then [FluidAudio](https://github.com/FluidInference/FluidAudio) runs Parakeet on the whole recording with Core ML. If live capture conversion fails, it transcribes the backup file.
4. **Paste** snapshots your clipboard, writes the transcribed text, sends a synthetic ⌘V via `CGEvent`, then restores your previous clipboard contents.

## Tweaking

- **Change the default hotkey**: edit `Shortcut.standard` in `Sources/splashaudio/Shortcut.swift`. Key codes come from `Carbon.HIToolbox` (e.g. `kVK_ANSI_D` for "D").

After any change: `./build-app.sh && cp -R "Splash Audio.app" /Applications/`.

## Development run

You can iterate without the app bundle:

```bash
swift run
```

Note: when run this way, **Terminal** (or whichever shell host you launched from) needs Accessibility permission — not splashaudio — because the hotkey + paste events come from Terminal's process. For day-to-day use, prefer the `.app` build.

Run `swift test` on macOS for the audio and clipboard regression tests. They don't download a model or need microphone or Accessibility permission.

To also transcribe a reference clip with the real model and time it, run the following with any 16-bit speech recording of the “ask what you can do for your country” line (`jfk.wav`):

```bash
SPLASHAUDIO_TEST_AUDIO=/path/to/jfk.wav swift test --filter testSpeechRecordedBeforeTheModelLoadsIsTranscribed
```

This opt-in test loads the on-device model and may download it if it isn't cached.

## Why not a paid dictation app?

This is a stripped-down clone. It only does what dictation needs: hotkey, transcribe, paste. No cloud, no subscription, no LLM cleanup pass. If you want raw speech-to-text that costs nothing per month, this is it.

## License

[MIT](LICENSE).
