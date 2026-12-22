# splashaudio

A free, local macOS dictation menu-bar app. Hold a global hotkey, speak, then release to paste your words at the cursor. Built on [WhisperKit](https://github.com/argmaxinc/WhisperKit) so transcription runs on-device, with no API keys and no per-minute fees.

Designed to replace paid dictation tools for everyday use.

Open source under the MIT license — fork it, change it, ship it.

## Requirements

- macOS 14 (Sonoma) or later, on an Apple silicon or Intel Mac
- Internet access on first launch and ~500 MB free disk space for the default English model

## Install the private Mac build

1. Quit any running copy of Splash Audio. Open the downloaded **.dmg**, then drag `Splash Audio.app` onto its **Applications** shortcut. Replace the previous copy if prompted. Builds 1 and 2 were called `splashaudio.app`: remove that older copy from **Applications** so you don't open it by mistake. If you downloaded the **.zip** instead, unzipping is only the first step: move the extracted app to **Applications**. You can also use **Install in Applications…** in the setup window if you opened an extracted copy elsewhere.
2. In **Applications**, double-click `Splash Audio.app` (not the download). The private build is ad-hoc signed, not notarized. If macOS blocks it, check **System Settings → Privacy & Security** for **Open Anyway**. Use it only for a download you trust. If macOS blocks the download or installed app and doesn't offer **Open Anyway**, stop and contact the person who provided the build.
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

The first build pulls WhisperKit from GitHub and compiles in release mode — a few minutes. Subsequent builds are fast.

To create the drag-to-Applications disk image after building, run `./make-dmg.sh /path/to/SplashAudio.dmg` from a macOS desktop session. If macOS asks to let your terminal control Finder, allow it so the script can save the window layout.

## One-time permissions

1. **Microphone**: Choose **Open Microphone Settings…** in the setup window or menu, then click **Allow** in the macOS prompt. If you previously declined, the same button opens System Settings, where you can enable **Splash Audio**.
2. **Accessibility** (required for Splash Audio to paste at the cursor): Choose **Open Accessibility Settings…** in the setup window or menu and enable **Splash Audio**. If it's missing, click `+` and add `/Applications/Splash Audio.app`.

If macOS asks you to quit and reopen after a permission change, do so. If the menu says the shortcut is unavailable, free up **⌘⇧;** in the app using it. Splash Audio retries automatically, or you can click **Try Again** in Setup.

## Usage

- Hold **⌘⇧;** while speaking. The menu bar icon turns red, and splashaudio transcribes while you talk.
- Release the shortcut to finish transcription and paste at your cursor. Or quickly tap it (less than 0.3 seconds) to record hands-free, then press it again to stop.
- Wait for the menu bar to leave **Transcribing…** before starting another recording.
- If no speech is detected, nothing is pasted. The menu distinguishes no speech from a failed transcription.
- Works in any app — including terminal apps like Terminal and iTerm.

On first launch, Splash Audio downloads the more accurate `small.en` model (~490 MB) to `~/Library/Application Support/Splash Audio/`. The setup window and menu bar show download progress and then switch to **Loading model…** while it prepares for dictation. Upgrading from builds 1 or 2 may require another model download. If setup fails, use **Error Details…** in the setup window to see why, then choose **Retry Model Setup**. Audio stays on your Mac.

## How it works

1. **Global hotkey** uses Carbon to receive press and release events regardless of which app is focused.
2. **Recording** streams 16 kHz mono samples from an `AVAudioEngine` microphone tap and saves a temporary backup. If live capture can't start, the app records to a file instead.
3. **Transcription** runs while you speak using WhisperKit's local Core ML pipeline. It confirms words that agree across successive passes, even within one segment, and leaves a short overlap for the next pass. On release it only decodes the remaining tail if needed. If streaming fails, it transcribes the backup file.
4. **Paste** snapshots your clipboard, writes the transcribed text, sends a synthetic ⌘V via `CGEvent`, then restores your previous clipboard contents.

## Tweaking

- **Prefer speed or a smaller download**: quit the app, run `defaults write com.christiankarren.splashaudio DictationModel -string base.en`, and reopen it. `base.en` uses about 150 MB but makes more transcription errors. To switch back, run `defaults delete com.christiankarren.splashaudio DictationModel` and reopen the app.
- **Change the hotkey**: edit the `modifiers` and `keyCode` in `Sources/splashaudio/HotkeyManager.swift`. Key codes come from `Carbon.HIToolbox` (e.g. `kVK_ANSI_D` for "D").

After any change: `./build-app.sh && cp -R "Splash Audio.app" /Applications/`.

## Development run

You can iterate without the app bundle:

```bash
swift run
```

Note: when run this way, **Terminal** (or whichever shell host you launched from) needs Accessibility permission — not splashaudio — because the hotkey + paste events come from Terminal's process. For day-to-day use, prefer the `.app` build.

Run `swift test` on macOS for the audio and clipboard regression tests. They don't download a model or need microphone or Accessibility permission.

To also compare real-time chunked transcription with batch transcription and measure how much audio the last decode processed, run:

```bash
SPLASHAUDIO_TEST_AUDIO=.build/checkouts/WhisperKit/Tests/WhisperKitTests/Resources/jfk.wav swift test --filter testLiveChunksMatchBatchOnReferenceAudio
```

This opt-in test loads the on-device model and may download it if it isn't cached.

## Why not a paid dictation app?

This is a stripped-down clone. It only does what dictation needs: hotkey, transcribe, paste. No cloud, no subscription, no LLM cleanup pass. If you want raw speech-to-text that costs nothing per month, this is it.

## License

[MIT](LICENSE).
