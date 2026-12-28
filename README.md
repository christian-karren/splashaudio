# Talkbot

A free, local macOS dictation menu-bar app. Hold a global hotkey, speak, then release to paste your words at the cursor. Built on [FluidAudio](https://github.com/FluidInference/FluidAudio) so transcription runs on-device, with no API keys and no per-minute fees.

Designed to replace paid dictation tools for everyday use.

Open source under the MIT license — fork it, change it, ship it.

## Requirements

- macOS 14 (Sonoma) or later, on an Apple silicon or Intel Mac
- About 500 MB of disk space for the app and its bundled English speech model. No internet connection is needed to dictate.

## Install the private Mac build

1. Quit any running copy of Talkbot. Open the downloaded **.dmg**, then drag `Talkbot.app` onto its **Applications** shortcut. Replace the previous copy if prompted. If upgrading from before the rename, remove `Splash Audio.app` (or `splashaudio.app` for builds 1 and 2) from **Applications** so you don’t open it by mistake. If you downloaded the **.zip** instead, unzipping is only the first step: move the extracted app to **Applications**. You can also use **Install in Applications…** in the setup window if you opened an extracted copy elsewhere.
2. In **Applications**, double-click `Talkbot.app` (not the download). The private build is self-signed, not notarized. If macOS blocks it, check **System Settings → Privacy & Security** for **Open Anyway**. Use it only for a download you trust. If macOS blocks the download or installed app and doesn't offer **Open Anyway**, stop and contact the person who provided the build.
3. If macOS permissions are missing, Talkbot asks for them. Once granted, the window closes and a shortcut tip appears under the menu-bar icon. Focus a text field in another app and tap either **Option** key by itself to dictate. Reopen Talkbot from **Applications** to see the tip again.

## Build & install

Building the universal app from source requires Xcode; the private download doesn't.

```bash
git clone https://github.com/christian-karren/splashaudio.git
cd splashaudio
./build-app.sh
mv "Talkbot.app" /Applications/
open "/Applications/Talkbot.app"
```

The first build pulls FluidAudio from GitHub and the speech models from Hugging Face, then compiles in release mode. Subsequent builds reuse the files in `.build`.

To package a private build, use the same **Splash Audio Private Release** code-signing identity in the login keychain on the release Mac each time. In Keychain Access, select a self-signed **Code Signing** certificate (Certificate Assistant → Create a Certificate) if provisioning a new release Mac. Reuse the existing identity when moving between build machines; store its private key securely outside the repository. Use the certificate fingerprint shown by `security find-identity -p codesigning`:

```bash
SPLASHAUDIO_SIGNING_IDENTITY=<40-hex-fingerprint> ./build-app.sh
codesign -d -r- "Talkbot.app"
```

The designated requirement should contain the bundle identifier and the certificate leaf, not a build-specific code hash. A new certificate or an upgrade from an older ad-hoc build may require granting permissions again. Unset the variable for local ad-hoc development builds. Test downloads with normal Gatekeeper settings; recipients should not install or trust a signing certificate.

To create the drag-to-Applications disk image after building, run `./make-dmg.sh /path/to/Talkbot.dmg` from a macOS desktop session. If macOS asks to let your terminal control Finder, allow it so the script can save the window layout.

## One-time permissions

1. **Microphone**: Choose **Grant Access…** in the permissions window, then click **Allow** in the macOS prompt. If you previously declined, choose **Open Settings…** in the Microphone row and enable **Talkbot**.
2. **Accessibility** (required for Talkbot to paste at the cursor): Choose **Open Settings…** in the Accessibility row and enable **Talkbot**. If it's missing, click `+` and add `/Applications/Talkbot.app`.
3. **Input Monitoring** (for the Option shortcut): Choose **Open Settings…** in the Input Monitoring row and enable **Talkbot**. If macOS asks, quit and reopen Talkbot. Custom shortcuts such as **⌘⇧;** don't need this permission.

If the switch is already on but Talkbot still shows Accessibility as missing, return to the permissions window and choose **Reset & Re-grant**. This clears only Talkbot’s Accessibility entry. Add the copy in Applications and turn it on again. If macOS asks you to quit and reopen after a permission change, do so. If the menu says the shortcut is unavailable, free it in the app using it (Talkbot retries automatically) or choose **Fix Shortcut…**.

## Usage

- Briefly tap either **Option** key by itself (or tap your custom shortcut) to start dictating. Sound waves appear beside the Talkbot icon in the menu bar while you speak.
- Press **Esc** while recording to discard it. Nothing is pasted.
- Tap the shortcut again to stop recording, transcribe, and paste at your cursor.
- Wait for the menu bar to leave **Transcribing…** before starting another recording.
- If no speech is detected, nothing is pasted. The menu distinguishes no speech from a failed transcription.
- Works in any app — including terminal apps like Terminal and iTerm.
- A space follows each pasted dictation, so the next one doesn't run into it.
- If the paste can't be sent, or no text field is focused (detected in Chrome, Safari and Finder), your words stay on the clipboard. Not every app reports its focus, so if they were pasted somewhere unexpected or nowhere, choose **Copy Last Dictation** from the menu. It's kept only until you quit.

From the menu bar you can also:

- **Change Shortcut…**: use ⌃ or ⌥ with a key, ⌘⇧ with a key, or a function key.
- **Microphone**: follow the system default or pick a specific input. If the chosen one isn't available, the system default is used and you're told.
- **Launch at Login**: off until you turn it on.

Talkbot ships with Parakeet TDT 0.6B v2 and Silero voice detection and starts loading them at launch. You can record while the model loads; the recording is kept and transcribed once it’s ready. If you switch apps before then, the text is left on the clipboard. If the model can’t load, the menu offers **Error Details…** and **Retry Model Load**. Audio stays on your Mac.

## How it works

1. **Global hotkey** uses Carbon to receive press and release events regardless of which app is focused.
2. **Recording** streams 16 kHz mono samples from an `AVAudioEngine` microphone tap and saves a temporary backup. If live capture can't start, the app records to a file instead.
3. **Transcription** happens when you release. Silero voice detection skips recordings without speech, then [FluidAudio](https://github.com/FluidInference/FluidAudio) runs Parakeet on the whole recording with Core ML. If live capture conversion fails, it transcribes the backup file.
4. **Paste** snapshots your clipboard, writes the transcribed text, sends a synthetic ⌘V via `CGEvent`, then restores your previous clipboard contents.

## Tweaking

- **Change the default hotkey**: edit `Shortcut.standard` in `Sources/splashaudio/Shortcut.swift`. Key codes come from `Carbon.HIToolbox` (e.g. `kVK_ANSI_D` for "D").

After any change: `./build-app.sh && cp -R "Talkbot.app" /Applications/`.

## Development run

You can iterate without the app bundle:

```bash
swift run
```

Note: when run this way, **Terminal** (or whichever shell host you launched from) needs Accessibility permission — not Talkbot — because the hotkey + paste events come from Terminal's process. For day-to-day use, prefer the `.app` build.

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
