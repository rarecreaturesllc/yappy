# yap

On-device dictation for Apple silicon Macs running macOS 26 or later. Built in Swift with a menu bar control and a live transcript that floats over your work.

<p align="center"><img src="docs/yap.png" width="360" alt="yap’s lilac dog mascot, Option–Space shortcut, Parakeet V3 switch and Start dictation button"></p>

## Dictate

1. **Tap Option–Space** and wait for the waveform. Grant microphone access the first time.
2. Speak, then **tap Option–Space again** to stop. For a short thought, hold the shortcut while speaking and release to finish.
3. When you see **Copied**, press **⌘V** in the destination app.

Click × to discard a recording or ✓ to finish. Sessions stop after five minutes. Closing the setup window leaves yap in the menu bar. Use its waveform icon to reopen settings or quit.

<p align="center"><img src="docs/live.png" width="390" alt="A live transcript with a waveform, discard button and finish button"></p>

If another utility owns Option–Space, use the menu bar to start dictation or free the shortcut and reopen yap.

## Speech and privacy

- Apple SpeechAnalyzer streams US English on device. macOS may download speech assets on first use.
- **Parakeet V3** is optional. Enabling it downloads model files from Hugging Face through [FluidAudio](https://github.com/FluidInference/FluidAudio). Apple still provides the preview. Parakeet runs a second pass on the recorded samples when you stop. If that pass fails, yap uses Apple’s transcript. Turning it off releases the model from memory and leaves downloaded files cached.
- The sandbox allows microphone input and outbound connections for model downloads. There is no account, analytics, cloud transcription, keyboard monitoring, or request for Accessibility or System & App Protection Override.
- Audio stays in memory during processing. The app keeps no transcript history. Successful dictation replaces the local clipboard and requests local-only pasteboard handling. Other apps, including clipboard managers, can retain copied text. Discarding a recording leaves the clipboard alone.

## Build locally

Use Xcode 26 or later with Swift 6.2 or newer and a macOS 26+ SDK. Run from a logged-in graphical session. Swift Package Manager fetches the pinned dependency on the first build.

```sh
git clone https://github.com/rarecreaturesllc/yap.git
cd yap
./build.sh
```

The script generates the app icon and previews, signs the sandboxed app ad hoc, and verifies the extracted archive. Open `.build/yap.zip` in Finder to unpack it. The archive is for local development and has no Developer ID notarization.

## Verify

`./check.sh` builds the app and runs a synthetic multi-sentence recording through the same resampler, speech analyzer and transcript assembly used for live dictation. It checks partial results and duplicate phrases after pauses. It requires the Samantha system voice and does not use a microphone.

For a device check, test both shortcut gestures in a text editor, confirm the cursor stays in place, then paste. Test discard with a known clipboard value, disconnect the microphone mid-session, and try the optional model both online during setup and offline afterward.

Inspired by [Handy](https://github.com/cjpais/Handy) and [VoiceInk](https://github.com/beingpax/VoiceInk). The dog, interface and app code are original. FluidAudio’s Apache 2.0 license is included in the app bundle.
