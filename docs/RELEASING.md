# Testing and releases

## Preflight

Run `./check.sh` with the Samantha voice and Apple speech assets available. The synthetic fixture contains three phrases with long pauses. Tests check for missing and duplicated words, 36 sample rate and buffer combinations, right-channel speech, short and quiet clips, and interruption handling. Native tests include composition, a changed target, Unicode selections and clipboard preservation.

On a Mac with yappy already installed, quit the menu bar app first. Run the following against the **installed** bundle. The source check briefly selects the approved input source and restores the keyboard. Reopen yappy afterwards.

```sh
"$HOME/Library/Input Methods/yappy.app/Contents/MacOS/yappy" --check-input --check-source
```

The optional `--test-parakeet` command takes an audio file readable by the sandbox. Use the same generated `fixture.aiff` from `check.sh`. It checks the installed model without fetching a new one. It runs two passes and a quiet version. If `yes.aiff` is present beside the fixture, it also tests a short “Yes”. Use synthetic samples and a disposable working directory. Never package test recordings or transcripts in a release.

## Cross-app checks

Use local, disposable drafts in TextEdit, Safari and Firefox. Start with a known clipboard value and your usual keyboard layout.

1. Start with ⌥ Space. Finish one dictation with Return and another with ⌥ Space. Test keypad Enter separately. Each should insert exactly once without submitting the draft.
2. Repeat after manually typing a space and after a line break. Replace a selected word. Confirm the expected spacing and that pasted content never appears.
3. Change fields and switch windows within the same app. Move to a different app during final processing. A stale destination should receive nothing. Check the field before a manual retry.
4. Try Toggle, Hold and Auto. Test short taps, long presses, repeated key-down, Escape during processing and rapid starts. Confirm the microphone stops, the original layout returns and the clipboard remains unchanged.
5. Test a very quiet phrase, a single short word, multiple pauses, a disconnected microphone and offline recognition after initial setup. Check compact mode independently.
6. Search a transcript, stage it for insertion and clear History. The pending copy should go away. Restart and confirm that the removed entries stay gone.
7. Turn Submit on Return off. Test a disposable unsent draft in the ChatGPT Mac app. Compare a process left open during installation with a fresh launch. Check that only the branded yappy recorder opens. Finish with ⌥ Space first, then test Return while the recorder is listening. Check for one insertion per phrase and no chat submission. Leave the editor and draft open across a Sparkle update. Confirm the same process can receive a second sample with the keyboard restored. If no connection is made, refocus the field and retry before testing a relaunch.
8. Switch among all three shortcut choices. Check that the home keycaps follow the active choice, even after a relaunch. With a second test process holding an exclusive shortcut, a failed change must preserve the previous working shortcut. For a recovery test, drag a pending phrase into a disposable draft and dismiss it. The general clipboard should stay the same.
9. Stream a synthetic phrase in 100 ms audio chunks at real time. Measure time to first nonempty preview on cold and warm runs. Verify preview through finishing, compact mode, and final output independently.
10. Click in the live preview and backspace a word, correct an earlier word, then dictate a second phrase. Check that the first correction survives in the field and History. Clear everything and finish. Verify zero new entries and no insertion.
11. Use a local native test editor that counts Return actions and has no send or network capability. Leave Submit on Return on. Verify exactly one insertion before a single Return when the paper plane fills in. Check keypad Enter separately. Type before speaking and confirm the first character appears in the empty recorder. Pause for the filled plane, type more, backspace and verify a single Return action. Confirm that Escape, the checkmark, retries and switching apps never send. With Accessibility, confirm that clicking into the live words and a slow transcription still send once. Without Accessibility, verify Safari and Firefox stay insert-only. With Accessibility granted, test the offline chat field in Safari and Firefox. Verify clipped text, a focused button and secure fields never trigger Return. Disable the yappy input source and repeat in TextEdit, Safari, Firefox and an Electron app to exercise the Accessibility and typing routes. Repeat with access revoked. In Google Chrome, open [the offline chat field](../Tests/SuggestedPrompt.html#chat) locally with `#chat` at the end of the URL. Enable Submit on Return, type test in the recorder and press Return once. Expect one exact submission. Repeat with keypad Enter and a spoken draft, checking the event order and submitted text. Disable the setting and verify Return only inserts. Restore the original preference.
    Repeat with a newly opened, empty native editor and an offline Electron contenteditable field. Do not type in the destination before starting. Run typed-first and spoken-first independently. Count only noncomposing Return actions, verify the submitted text and an empty field afterward, and check the original keyboard is restored. Confirm that the dashboard never opens during reconnection.
    Load Tests/SuggestedPrompt.html in the offline Electron fixture with the composer identifier mapped to the test bundle in the test build only. Type test and press Return immediately. Expect one exact match and zero suggestions accepted. Repeat with a typo and Backspace. In a fresh field, verify Escape clears the composition without a submission.
12. Click the dog to open Settings, click again to close the window, then click once more to reopen it. Verify right-click and Control-click show only Settings, Check for Updates and Quit yappy, then verify a normal click still opens Settings. Check jaw movement with speech, silence and Reduce Motion. Confirm the checkmark is visible on the first frame and that only a filled plane indicates Submit on Return is available.
13. Drag the recorder by its dog or waveform during dictation. Check the saved position on the next recording, text selection, both buttons and the light appearance over a white window. Check that the Insertion shortcut opens Text Input settings without changing any keyboard preferences.

## Browser insertion

Open [the local browser fixture](../Tests/Browser.html) in Safari, Firefox or Chrome. Click the menu bar dog and choose **Insertion → Try sample text**. The fixture uses only local fields and blocks form submissions. Reset restores the initial caret or selection. Use **Next** to move through the cases. The consecutive test needs two samples. The last field is a safe destination for Retry.

With Safari open before installing the update, open a disposable tab and press ⌘L. Dictate a sample with ⌥ Space and finish with Return. Confirm the address bar contains the sample once, no search runs, and the keyboard layout is restored. Repeat with the existing address selected.

In Safari, confirm the length-limited and canceled fields keep the whole sample available in the panel and receive only one attempt each. Some other browsers acknowledge an edit even if their page drops it. Check the actual field and the event counters in every browser. Test ⌥ Space and Return separately in an unsent draft.

`./scripts/check-webkit.sh` runs the same fixture offline against WebKit’s native text input responder. The page supplies selection offsets and context in this test. It does not exercise the foreground application handoff, global shortcut or microphone. The full `./check.sh` includes this check.

## Build and publish

The app’s stable bundle ID, connection name and Sparkle keychain account retain the original `yap` identifier. Changing them can break existing installations. The product and repository are **yappy**.

1. Increase both version strings in `Info.plist`. Leave the existing feed in place for generation. Write short plain-text release notes.
2. Configure a Developer ID Application identity in `DEVELOPER_ID_APPLICATION`. Supply `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID` in the environment. Keep the existing Sparkle Ed25519 private key in Keychain under `com.rarecreaturesllc.yap`. Never commit private credentials.
3. Run `./scripts/prepare-release.sh /path/to/notes.txt` from the repository root. It tests, signs nested code first, notarizes and staples the app, checks Gatekeeper and the extracted archive, then generates a local feed. It does not upload the release.
4. Review the generated feed and confirm older entries still refer to their original URLs. Commit the versioned source, publish the corresponding `vX.Y.Z` GitHub release and attach the exact verified ZIP.
5. Download that public asset again. Run `swift scripts/verify-update.swift /path/to/generated/appcast.xml /path/to/downloaded.zip` and compare the SHA-256 value with the prepared archive. A changed ZIP needs a new signature.
6. Publish the generated `appcast.xml` to the repository root on `main` only after the public download verifies. Fetch the feed from the URL in `Info.plist` and verify it again. Check for Updates from the previous version, install, and check the installed version, signature, keyboard registration and menu bar.

## Website disk image

After verifying the signed update ZIP, run `./scripts/installer.sh /path/to/yappy-VERSION.zip` with the same signing environment as prepare-release.sh. This uses the ZIP unchanged, tests installation and simulated removal in a temporary Library, and signs and notarizes the installer disk image in `.build/out/`. Keep the ZIP for Sparkle.

Mount the image and check both Install yappy.app and Uninstall yappy.app with Gatekeeper. Verify Cancel leaves the installation intact. Test confirmed removal only in a disposable account with a second keyboard layout and Open at Login enabled. Publish the DMG under /downloads/ on both sites and update the yappy pages to point to the new filename. Check the live SHA-256 against the local image.
