# splashaudio

A free, local macOS dictation menu-bar app. Hold a global hotkey, speak, then release to paste your words at the cursor. Built on [WhisperKit](https://github.com/argmaxinc/WhisperKit) so transcription runs on-device, with no API keys and no per-minute fees.

Designed to replace paid dictation tools for everyday use.

Open source under the MIT license — fork it, change it, ship it.

## Requirements

- macOS 14 (Sonoma) or later; the private download is for Apple silicon Macs
- Internet access on first launch and ~500 MB free disk space for the default English model

## Install the private Mac build

1. Unzip the downloaded archive, quit any running copy of splashaudio, and move `splashaudio.app` to **Applications**. Replace the previous copy if prompted.
2. Double-click the app. If macOS blocks this build, go to **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway**. Only do this for a build you trust. The private build is ad-hoc signed, not notarized.
3. Look for the splashaudio icon in the menu bar (there is no Dock icon). Follow the permission prompts and wait for the menu to say **Ready**.

## Build & install

Building from source requires Xcode Command Line Tools (`xcode-select --install`); the private download doesn't.

```bash
git clone https://github.com/christian-karren/splashaudio.git
cd splashaudio
./build-app.sh
mv splashaudio.app /Applications/
open /Applications/splashaudio.app
```

The first build pulls WhisperKit from GitHub and compiles in release mode — a few minutes. Subsequent builds are fast.

## One-time permissions

1. **Microphone**: Click **Allow** when prompted. If you declined, choose **Open Microphone Settings…** from the splashaudio menu and enable **splashaudio**.
2. **Accessibility** (required for splashaudio to paste at the cursor): Choose **Open Accessibility Settings…** from the menu and enable **splashaudio**. If it's missing, click `+` and add `/Applications/splashaudio.app`.

If macOS asks you to quit and reopen after a permission change, do so. If the menu says the shortcut is unavailable, free up **⌘⇧;** in the app using it and reopen splashaudio.

## Usage

- Hold **⌘⇧;** while speaking. The menu bar icon turns red, and splashaudio transcribes while you talk.
- Release the shortcut to finish transcription and paste at your cursor. Or quickly tap it (less than 0.3 seconds) to record hands-free, then press it again to stop.
- Wait for the menu bar to leave **Transcribing…** before starting another recording.
- If no speech is detected, nothing is pasted. The menu distinguishes no speech from a failed transcription.
- Works in any app — including terminal apps like Terminal and iTerm.

On first launch, splashaudio downloads the more accurate `small.en` model (~490 MB) to `~/Documents/huggingface/`. Setup can take a few minutes. If it fails, check your connection and available disk space, then choose **Retry Model Setup** from the menu. Audio stays on your Mac.

## How it works

1. **Global hotkey** uses Carbon to receive press and release events regardless of which app is focused.
2. **Recording** streams 16 kHz mono samples from an `AVAudioEngine` microphone tap and saves a temporary backup. If live capture can't start, the app records to a file instead.
3. **Transcription** runs while you speak using WhisperKit's local Core ML pipeline. It confirms words that agree across successive passes, even within one segment, and leaves a short overlap for the next pass. On release it only decodes the remaining tail if needed. If streaming fails, it transcribes the backup file.
4. **Paste** snapshots your clipboard, writes the transcribed text, sends a synthetic ⌘V via `CGEvent`, then restores your previous clipboard contents.

## Tweaking

- **Prefer speed or a smaller download**: quit the app, run `defaults write com.christiankarren.splashaudio DictationModel -string base.en`, and reopen it. `base.en` uses about 150 MB but makes more transcription errors. To switch back, run `defaults delete com.christiankarren.splashaudio DictationModel` and reopen the app.
- **Change the hotkey**: edit the `modifiers` and `keyCode` in `Sources/splashaudio/HotkeyManager.swift`. Key codes come from `Carbon.HIToolbox` (e.g. `kVK_ANSI_D` for "D").

After any change: `./build-app.sh && cp -R splashaudio.app /Applications/`.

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
