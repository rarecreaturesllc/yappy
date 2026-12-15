# yappy

On-device dictation for Apple silicon Macs running macOS 26 or later. Built in Swift with a menu bar control and a live transcript that floats over your work.

<p align="center"><img src="docs/yappy.png" width="560" alt="yappy’s lilac dog mascot, Option–Space shortcut, insertion preferences and Start dictation button"></p>

## Native insertion setup

1. [Download the latest signed and notarized ZIP](https://github.com/rarecreaturesllc/yappy/releases/latest) and extract it and put **yappy.app** in `~/Library/Input Methods/` before opening it. Keep only one copy running. This version uses a new input method bundle identifier and a separate sandbox, so earlier preferences, transcripts and models do not migrate automatically.
2. Open **yappy → Insertion → Enable input source**. If needed, open System Settings → Keyboard → Text Input → Edit and add yappy. macOS may require a logout and login to discover a new input source.
3. Leave your usual keyboard selected. Try an unsent draft in TextEdit first. Verify that the caret receives exactly one transcript, the clipboard stays intact, and the previous keyboard returns.

<p align="center"><img src="docs/insertion.png" width="560" alt="Native input source setup for direct insertion"></p>

Native delivery uses InputMethodKit without requesting Accessibility, Input Monitoring or System & App Protection Override. Enabling a keyboard input source is still an explicit trust decision. The controller requests no ordinary key events. It inserts only when its client identifies the expected destination app. The destination is captured when you finish speaking. Moving within the same app can change which field receives the result.

Dictation inserts the final transcript directly. It never writes to the clipboard or simulates keystrokes. yappy preserves the words Parakeet returns, including recognized fillers and repetitions. The model can still infer punctuation or mishear words.

For spacing, yappy asks the editor for the character immediately before the cursor. It adds a single separating space when needed, skips existing whitespace and line breaks, and leaves selection replacements unchanged. If the editor does not provide context, yappy inserts the transcript as received. The separator is added only in the field, never to History.

## Dictate

On first launch, download Parakeet V3. Then use the dog in the menu bar to start dictation, open History or Settings, check for updates, or quit.

1. **Tap Option–Space** and wait for the waveform. Grant microphone access the first time.
2. Speak and press **Return**, **keypad Enter** or **Option–Space** to finish. Escape discards the recording. The overlay also has discard and finish buttons.
3. yappy switches input sources, inserts directly and restores your keyboard. If the editor does not connect immediately, yappy briefly moves keyboard focus away and back to reconnect it. Wait for the overlay to finish before typing. If yappy cannot confirm delivery, check the field first to avoid duplicates. Click an editable field and choose **Retry** on the overlay, or dismiss it to discard the pending insertion.

In Settings, enable **Hold Option–Space to talk** to finish on release instead. Menu bar dictation works in either mode. Sessions stop after five minutes. If another utility owns Option–Space, use the menu bar or free the shortcut and reopen yappy. If a temporary shortcut is unavailable, use the overlay controls.

<p align="center"><img src="docs/live.png" width="390" alt="A live transcript with a waveform, discard button and finish button"></p>

## History and settings

<p align="center"><img src="docs/history.png" width="48%" alt="History retention options and Delete All"> <img src="docs/settings.png" width="48%" alt="Dictation, text and app preferences"></p>

History stores text locally in the app sandbox. Choose **Off**, **1 day** (default), **2 days**, **7 days**, or **Forever**. A day is 24 hours. Expiration runs while yappy is running, on wake, and at the next launch if yappy was closed. Reducing the time limit immediately prunes older entries.

Select **Delete All** to remove the history file immediately without confirmation. Turning history off also clears the file. This does not erase clipboard contents, copies saved elsewhere or earlier backups. Audio is never saved by yappy.

Choose **System**, **Light** or **Dark** under **Settings → Appearance**. System follows macOS by default. Changes apply immediately to the window and dictation overlay and persist across launches.

Settings also control the overlay, stop sound, login startup, opening the window at launch and automatic update checks.

## Speech and privacy

- Microphone capture starts before the live US English preview initializes. Apple SpeechAnalyzer runs the preview independently. macOS may download speech assets on first use. Parakeet V3 runs locally for the final transcript using [FluidAudio](https://github.com/FluidInference/FluidAudio). yappy loads the installed model at launch, releases it after five idle minutes and reloads it when recording starts. On finish, Parakeet processes the audio without waiting for Apple Speech. If Parakeet fails, yappy falls back to Apple’s transcript.
- The app uses a microphone permission prompt. The sandbox permits network access for model downloads from Hugging Face and Sparkle update checks on GitHub. No account, cloud transcription, keyboard monitoring or Accessibility access is required.
- Only the manual Copy button in History writes to the clipboard. Clipboard managers may retain copied text.

## Updates

[Sparkle](https://sparkle-project.org/) checks the [update feed](https://raw.githubusercontent.com/rarecreaturesllc/yappy/main/appcast.xml) manually or automatically if enabled. Choose **Check for Updates…** in the dog menu to get the latest release. The app checks the archive signature against its embedded Ed25519 public key before extraction. No private signing key is distributed.

To publish a future update, increment both versions in Info.plist, sign and notarize the distribution build, and upload its versioned ZIP to [GitHub Releases](https://github.com/rarecreaturesllc/yappy/releases). Use the Sparkle distribution’s `bin/generate_appcast` with `--account com.rarecreaturesllc.yap` and the release download URL prefix. Publish the generated appcast after verifying the enclosure URL, version, length and signature. Keep the private key in Keychain with a secure backup.

## Build locally

Use Xcode 26 or later with Swift 6.2 or newer and a macOS 26+ SDK. Run from a logged-in graphical session. Swift Package Manager fetches the pinned dependency on the first build.

```sh
git clone https://github.com/rarecreaturesllc/yappy.git
cd yappy
./build.sh
```

The script generates the app icon and previews, signs the sandboxed app ad hoc, and verifies the extracted archive. Open `.build/yappy.zip` in Finder to unpack it. The archive is for local development and has no Developer ID notarization.

## Verify

`./check.sh` builds the app and runs a synthetic multi-sentence recording through the same resampler, speech analyzer and transcript assembly used for live dictation. It checks partial results, duplicate phrases after pauses, gesture handling, missing input targets, history retention across restarts and deletion from disk. It also runs the sandboxed bundle against an in-process AppKit editor over an anonymous proxy. This covers controller activation, selection replacement, repeated Unicode inserts, active composition rejection, target mismatch and clipboard preservation. It requires the Samantha system voice and does not use a microphone. It does not install or enable the input source, test real source switching, or verify live cross-app delivery.

With the installed app quit and its input source enabled, run `"$HOME/Library/Input Methods/yappy.app/Contents/MacOS/yappy" --check-input --check-source` to verify keyboard switching and restoration. Then reopen yappy and test both shortcut gestures in a text editor, confirm the transcript appears once at the caret and the clipboard stays unchanged. Test discard with a known clipboard value, disconnect the microphone mid-session, and try Parakeet offline after setup. Test Return and Escape in a draft document before using them in chat.

Inspired by [Handy](https://github.com/cjpais/Handy) and [VoiceInk](https://github.com/beingpax/VoiceInk). The dog, interface and app code are original. The bundle includes licenses for FluidAudio and Sparkle.
