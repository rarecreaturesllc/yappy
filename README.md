# yap

On-device dictation for Apple silicon Macs running macOS 26 or later. Built in Swift with a menu bar control and a live transcript that floats over your work.

<p align="center"><img src="docs/yap.png" width="560" alt="yap’s lilac dog mascot, Option–Space shortcut, Parakeet V3 switch and Start dictation button"></p>

## Dictate

On first launch, download Parakeet V3. Then use the dog in the menu bar to start dictation, open History or Settings, check for updates, or quit.

1. **Tap Option–Space** and wait for the waveform. Grant microphone access the first time.
2. Speak and press **Return**, **keypad Enter** or **Option–Space** to finish and copy. Escape discards the recording. The overlay also has discard and finish buttons.
3. Press **⌘V** to insert the result. yap never simulates keystrokes or sends a message for you.

In Settings, enable **Hold Option–Space to talk** to finish on release instead. Menu bar dictation works in either mode. Sessions stop after five minutes. If another utility owns Option–Space, use the menu bar or free the shortcut and reopen yap. If a temporary shortcut is unavailable, use the overlay controls.

<p align="center"><img src="docs/live.png" width="390" alt="A live transcript with a waveform, discard button and finish button"></p>

If another utility owns Option–Space, use the menu bar to start dictation or free the shortcut and reopen yap.

## History and settings

<p align="center"><img src="docs/history.png" width="48%" alt="History retention options and Delete All"> <img src="docs/settings.png" width="48%" alt="Dictation, text and app preferences"></p>

History stores text locally in the app sandbox. Choose **Off**, **1 day** (default), **2 days**, **7 days**, or **Forever**. A day is 24 hours. Expiration runs while yap is running, on wake, and at the next launch if yap was closed. Reducing the time limit immediately prunes older entries.

Select **Delete All** to remove the history file immediately without confirmation. Turning history off also clears the file. This does not erase clipboard contents, copies saved elsewhere or earlier backups. Audio is never saved by yap.

Settings also control the overlay, stop sound, filler removal, trailing space, login startup, opening the window at launch and automatic update checks.

## Speech and privacy

- Apple SpeechAnalyzer provides a live US English preview. macOS may download speech assets on first use. Parakeet V3 runs locally for the final transcript using [FluidAudio](https://github.com/FluidInference/FluidAudio). If the second pass fails, yap falls back to Apple’s transcript.
- The app uses a microphone permission prompt. The sandbox permits network access for model downloads from Hugging Face and Sparkle update checks on GitHub. No account, cloud transcription, keyboard monitoring or Accessibility access is required.
- Successful dictation replaces the local clipboard and requests local-only pasteboard handling. Clipboard managers may retain copied text.

## Updates

[Sparkle](https://sparkle-project.org/) checks the [update feed](appcast.xml) manually or automatically if enabled. The initial feed contains no release. The app checks the archive signature against its embedded Ed25519 public key before extraction. No private signing key is distributed.

To publish a future update, increment both versions in Info.plist, sign and notarize the distribution build, and upload its versioned ZIP to GitHub Releases. Use the Sparkle distribution’s `bin/generate_appcast` with `--account com.rarecreaturesllc.yap` and the release download URL prefix. Publish the generated appcast after verifying the enclosure URL, version, length and signature. Keep the private key in Keychain with a secure backup.

## Build locally

Use Xcode 26 or later with Swift 6.2 or newer and a macOS 26+ SDK. Run from a logged-in graphical session. Swift Package Manager fetches the pinned dependency on the first build.

```sh
git clone https://github.com/rarecreaturesllc/yap.git
cd yap
./build.sh
```

The script generates the app icon and previews, signs the sandboxed app ad hoc, and verifies the extracted archive. Open `.build/yap.zip` in Finder to unpack it. The archive is for local development and has no Developer ID notarization.

## Verify

`./check.sh` builds the app and runs a synthetic multi-sentence recording through the same resampler, speech analyzer and transcript assembly used for live dictation. It checks partial results, duplicate phrases after pauses, gesture handling, filler cleanup, history retention across restarts and deletion from disk. It requires the Samantha system voice and does not use a microphone.

For a device check, test both shortcut gestures in a text editor, confirm the cursor stays in place, then paste. Test discard with a known clipboard value, disconnect the microphone mid-session, and try Parakeet offline after setup. Test Return and Escape in a draft document before using them in chat.

Inspired by [Handy](https://github.com/cjpais/Handy) and [VoiceInk](https://github.com/beingpax/VoiceInk). The dog, interface and app code are original. The bundle includes licenses for FluidAudio and Sparkle.
