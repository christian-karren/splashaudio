# Talkbot

A free, local macOS dictation menu-bar app. Tap a global hotkey to start, speak, then tap it again to stop and paste your words at the cursor. Built on [FluidAudio](https://github.com/FluidInference/FluidAudio) so transcription runs on-device, with no API keys and no per-minute fees.

Designed to replace paid dictation tools for everyday use.

Open source under the MIT license — fork it, change it, ship it.

## Requirements

- macOS 14 (Sonoma) or later, on an Apple silicon Mac
- About 500 MB of disk space for the app and its bundled English speech model. No internet connection is needed to dictate.

## Install

1. When a release is available, download the signed and notarized `Talkbot.dmg` from [GitHub Releases](https://github.com/christian-karren/splashaudio/releases). Quit any running copy of Talkbot, open the disk image, then drag `Talkbot.app` onto its **Applications** shortcut. Replace the previous copy if prompted. If upgrading from before the rename, remove `Splash Audio.app` (or `splashaudio.app` for builds 1 and 2) from **Applications** so you don’t open it by mistake.
2. In **Applications**, double-click `Talkbot.app`.
3. If macOS permissions are missing, Talkbot asks for them. Once granted, the window closes and a shortcut tip appears under the menu-bar icon. Focus a text field in another app and tap either **Option** key by itself to dictate. Reopen Talkbot from **Applications** to see the tip again.

## Build & install

Building the Apple silicon app from source requires Xcode; the release download doesn't.

```bash
git clone https://github.com/christian-karren/splashaudio.git
cd splashaudio
./build-app.sh
mv "Talkbot.app" /Applications/
open "/Applications/Talkbot.app"
```

The first build pulls FluidAudio from GitHub and the speech models from Hugging Face, then compiles in release mode. Subsequent builds reuse the files in `.build`.

For a release, use an Apple **Developer ID Application** identity in the release Mac's keychain. Set `SPLASHAUDIO_SIGNING_IDENTITY` to the full identity name or the 40-hex certificate fingerprint shown by `security find-identity -v -p codesigning`. Provide one of the following notarization credential sets through the environment:

- `NOTARYTOOL_KEYCHAIN_PROFILE`: a profile saved by `xcrun notarytool store-credentials` (recommended).
- `APPLE_ID`, `APPLE_TEAM_ID`, and `APPLE_APP_SPECIFIC_PASSWORD`.
- `APP_STORE_CONNECT_API_KEY_PATH` (the path to the private `.p8` file), `APP_STORE_CONNECT_API_KEY_ID`, and `APP_STORE_CONNECT_API_ISSUER_ID`.

Keep private keys and credentials outside the repository. For example, with a saved keychain profile:

```bash
export SPLASHAUDIO_SIGNING_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export NOTARYTOOL_KEYCHAIN_PROFILE='talkbot-notary'
./build-app.sh && ./make-dmg.sh /path/to/Talkbot.dmg
```

Run packaging from a macOS desktop session. If macOS asks to let your terminal control Finder, allow it so the script can save the disk image layout. The build signs the app with Hardened Runtime and microphone access; the packaging script signs the disk image, submits it for notarization, and staples and validates the ticket. Without notarization credentials the script skips notarization; do not distribute that image. Unset the signing identity and notarization variables for local ad-hoc builds.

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
3. **Transcription** happens when you tap the shortcut again to stop recording. Silero voice detection skips recordings without speech, then [FluidAudio](https://github.com/FluidInference/FluidAudio) runs Parakeet on the whole recording with Core ML. If live capture conversion fails, it transcribes the backup file.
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
