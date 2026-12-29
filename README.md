# yappy

**Press ⌥ Space, speak, then press Return to send or ⌥ Space to insert.** yappy puts the transcript at your cursor and leaves the clipboard alone. Built in Swift for Apple silicon Macs running macOS 26 or later.

[Download yappy for Mac](https://github.com/rarecreaturesllc/yappy/releases/download/v0.5.26/yappy-0.5.26.dmg) · [Release notes](https://github.com/rarecreaturesllc/yappy/releases) · [Signed update feed](https://raw.githubusercontent.com/rarecreaturesllc/yappy/main/appcast.xml)

<p align="center"><img src="docs/yappy.png" width="555" alt="yappy’s dog mascot and the shortcuts for speaking, inserting and discarding text"></p>

## Get started

1. [Download the signed, notarized DMG](https://github.com/rarecreaturesllc/yappy/releases/download/v0.5.26/yappy-0.5.26.dmg). Quit yappy if it’s running. Open the DMG, double-click **Install yappy**, then click **Install**. The installer places **yappy.app** in your account’s `~/Library/Input Methods/` folder and opens it. You can eject the disk image.
2. Download Parakeet V3 once. In **Insertion**, choose **Enable input source** and review the macOS prompt. If macOS hasn't discovered yappy yet, sign out and back in, then try again.
3. Leave your usual keyboard selected. Click a text field in an unsent draft, press **⌥ Space**, allow microphone access on first use, and speak when the waveform appears.
4. Press **Return** or **keypad Enter** to insert and send, or **⌥ Space** to only insert. **Escape** discards the recording. Click the menu bar dog to open **Settings**. Click it again to close the window. Right-click or Control-click it for **Settings**, **Check for Updates** and **Quit yappy**.

Drag the dog, yappy name or waveform in the recorder to move it while you speak. The next recording opens at the same relative position on the display under your pointer. You can still click the words to edit them.

yappy stays out of the ⌘Tab and ⇧⌘Tab app switcher. To pin it, drag `~/Library/Input Methods/yappy.app` from Finder to the Dock. Click the pinned icon while yappy is running to reopen the dashboard on the last page you used. Closing the window keeps dictation available.

The menu bar dog moves its jaw in time with your voice unless Reduce Motion is on. The checkmark finishes dictation and the × discards it. Return finishes dictation and sends. The shortcut and checkmark only insert.

If another window opens with ⌥ Space, choose **Settings → Dictation shortcut** and try **⇧⌥ Space** or **⌃⌥ Space**. You can also click the dog and choose **Dictation → Start dictation**. A failed shortcut change leaves your previous working shortcut in place. If a temporary key is unavailable, use the overlay controls.

<p align="center"><img src="docs/live.png" width="396" alt="Live speech preview, elapsed time, waveform, discard and insert buttons"></p>

## Correct a word while speaking

Start typing as soon as the recorder opens, even before you speak. The original app stays in front while the recorder accepts your keystrokes. Press Return or ⌥ Space to insert the combined draft. Use Backspace, select a phrase to replace it, or press ⌘A and Delete to start over. The microphone stays on. Each correction keeps the words visible at that moment and starts a fresh segment for further speech. For best results, let the last word appear before editing. Finishing an empty draft inserts and saves nothing. With **Hide live text** enabled, typing reveals the editor while speech stays hidden until you finish.

## Personal dictionary

<p align="center"><img src="docs/remember.png" width="414" alt="Remember the correction from git hub to GitHub in the live recorder"></p>

Open **Dictionary → Add rule** (⌘N). Enter the versions you hear on separate lines, such as “git hub” and “get hub”, then enter “GitHub” under **Replace with**. Press ⌘F to search either side of a rule. Click a rule to edit or delete it.

Turn on **Dictionary → Suggest rules as I correct words** to save corrections from the live recorder (off by default). Correct a short word or phrase there, check the suggested change and click **Remember** to save it immediately, even if you later discard the recording. Ignoring the suggestion keeps the edit just for that draft. With **Hide live text** on, add rules from Dictionary instead.

Rules match whole words and phrases regardless of capitalization. The longest match wins, and replacements run once on recognized speech. Typed edits, earlier History entries and insertion retries stay as written. Rules are stored separately on this Mac and survive clearing or turning off History.

## Submit with one Return

Press **Return** to insert your words and send them. This is on by default. Turn off **Settings → Submit on Return** if you want Return to only insert.

For Return to send in Safari and other apps, click **Allow Accessibility so Return can always send…** in Settings and allow yappy in **System Settings → Privacy & Security → Accessibility**. On macOS 27, this screen may be called **System & App Protection Override**. This is a broad system permission that can allow control of your Mac. If yappy is missing, add `~/Library/Input Methods/yappy.app`. A filled plane means Return can send. An outline means insert only.

With Accessibility enabled, yappy inserts through its input source first. If the app doesn't connect, it finds the focused text field and types or inserts the words there. It never types into anything it can't recognize as a text field. yappy then checks the field where the app allows it, and presses Return once. If the check finds the text missing, it doesn't press Return. In a chat, Return can send the entire draft. It can also start a new line, run a command or navigate from an address bar, just like the key on your keyboard. If your text lands but Return can't follow, the recorder says so.

Use **⌥ Space** or the checkmark to insert without sending. You can click into the recorder and edit before pressing Return. Without Accessibility, compatible native apps and Chrome can still use the input method’s physical Return path. Other browsers stay insert-only.

## Choose how to talk

| Setting | How it works |
| --- | --- |
| Toggle (default) | Press the shortcut to start. Press it again or press Return to insert. |
| Hold | Hold the shortcut while speaking. Release to insert. |
| Auto | Tap for Toggle or hold for at least 300 ms for Hold. |

A new press during a short final transcription can start the next dictation once the previous one lands. Wait for the waveform before speaking again. Escape cancels a queued start. Recording stops at five minutes.

**Settings** also includes System, Light and Dark appearance, sound on stop, overlay placement, launch at login and update checks. Choose **Hide live text** to keep the waveform and timer while skipping the live speech recognizer.

## How text reaches the cursor

To try a field without speaking, click the dog and choose **Insertion → Try sample text**. Click the field, check the app named on the yappy panel, then press **Insert**. If the wrong app is shown, bring the intended app to the front and click the field again. This uses the same native delivery as dictation and leaves History untouched.

yappy uses [Apple InputMethodKit](https://developer.apple.com/documentation/inputmethodkit). Direct insertion requires trusting yappy as an input source. macOS warns that input sources can access typed text while selected. Insertion works without Accessibility. With Submit on Return enabled, the input method can temporarily handle typing and Backspace in the recorder.

Optional Accessibility access lets a separate, signed helper outside the recorder’s sandbox read the focused editor’s value and selection, insert or type text when the input source cannot connect, and post Return to the original app. If the input source can't connect to an Electron app, the helper briefly asks that app to describe its fields, then turns that off again. The helper keeps the field snapshot in memory for the recording and does not save it to History. Revoke permission in macOS Accessibility settings at any time.

While yappy runs, it requests exclusive use of its selected system shortcut so other apps registered for the same hotkey don’t also open. Choosing a different shortcut or quitting yappy releases it. No other app’s settings change.

For ordinary insertion, yappy remembers the foreground app when you start recording. For a new connection it briefly selects its input source while recognition finishes. A slow transcription releases that early selection after a quarter of a second. To insert, yappy verifies the client, inserts once and restores your keyboard. Consecutive dictations can reuse a confirmed connection in the same foreground app. Some editors need a brief focus change to connect. If your microphone disconnects, the words so far wait in the recorder for you to check and insert. You can switch apps while speaking and come back before you finish. Finishing in another app, or switching during recognition, stops automatic delivery and leaves the draft available for Retry. Moving within one app can change the destination field.

At an empty selection, yappy asks the editor for the adjacent character to decide where a space belongs. At the start of a line or after whitespace it checks the right side, including a second UTF-16 unit if needed for an emoji. For example, dictating “my” between “Hello ” and “friend” produces “Hello my friend”. Before replacing selected text, yappy compares up to eight UTF-16 units inside the selection and rechecks the target. For longer selections it compares the first and last four units. It can miss a change in the middle. It inserts the exact transcript. After an edit, yappy asks the editor to read back the range it tried to insert. These checks can catch a rejected edit or a changed selection, but they cannot distinguish all fields in the same app. No surrounding text or extra separator goes into History. The model may add punctuation or mishear words. Only your dictionary rules change the recognized wording.

- **Safari address bar stays empty** — If Safari doesn’t connect, click **Copy** on the recorder and press **⌘V** in the address bar. Copy replaces the clipboard only when you click it. You can also drag the text. Choosing **Retry** can briefly switch focus to reconnect.
- **An editor shows Retry** — A field may reject text, accept only part of it, or move the cursor while formatting it. yappy checks the resulting cursor position and inserted text and keeps the full transcript available when it cannot confirm the edit. Check the field first. Retry inserts the full text again, so remove any partial insertion or choose another field.
- **ChatGPT or another editor doesn’t connect** — yappy refreshes its input source on installation and updates. If an open editor misses the change, yappy automatically tries to reconnect before showing **Retry**. Click the field and retry, or drag the words from the six dots. A host that still holds old input state may need a relaunch after saving drafts. yappy never quits another app.
- **No text appeared** — Check the field first if delivery was uncertain. Some custom controls, protected fields and active input compositions cannot accept native insertion. For a regular field you can also drag your words from the six dots on the panel into the editor. Dismiss the panel after a successful drop. yappy never pastes. It types only with Accessibility enabled, into a recognized text field.
- **An editor still refers to “yap”** — Keep the current filename and reopen the editor. On older installations macOS can retain the old input source location. Sign out of macOS and back in if reopening is insufficient.
- **Keyboard input menu** — Setup hides the macOS Input menu for all keyboards once yappy is enabled. To restore it, choose **Insertion → Open Text Input Settings…** (or System Settings → Keyboard → Text Input → Edit). Turn on **Show Input menu in menu bar**. The dog stays available either way.

<p align="center"><img src="docs/insertion.png" width="525" alt="Input method status and keyboard setup"></p>

## History and privacy

<p align="center"><img src="docs/history.png" width="48%" alt="History retention and Delete All"> <img src="docs/settings.png" width="48%" alt="Appearance, shortcut modes, overlay and app settings"></p>

History stores text locally in yappy’s sandbox. Choose **Off**, **1 day** (default), **2 days**, **7 days**, or **Forever**. A day is 24 hours. Expiration runs while yappy is open, on wake and at the next launch. Shortening retention immediately removes older transcripts. **Delete All** removes the history file without a confirmation dialog, including results hidden by search. Turning History off also clears it. Delete All and Off prevent an in-progress recording from being saved, even if you turn History back on. If you quit while a finished transcript is waiting for its editor, yappy saves the final text when History allows it. Discarding before delivery finishes skips that save. This cannot remove earlier backups or copies saved elsewhere.

Press **⌘ F** in History to search. Choose **Insert**, click a text field and use the floating Insert button. In History, only the explicit **Copy** button writes to your clipboard. Clipboard managers may retain copied text.

Audio stays in memory. [FluidAudio](https://github.com/FluidInference/FluidAudio) runs Parakeet V3 locally. The model warms at launch and unloads after five idle minutes. For a faster US English preview, yappy prepares one on-device Apple speech analyzer without opening the microphone. It uses installed dictation assets when available and otherwise requests fast partial speech results. Words stay visible during final processing. Apple Speech can also provide a fallback transcript. The final Parakeet pass can finish independently of the preview. The app uses the network for model downloads and update checks. macOS may download Apple speech assets. There is no cloud transcription or yappy account.

## Uninstall

Finish dictating, open the disk image and double-click **Uninstall yappy**. If you updated through Sparkle, you can also press **⇧⌘G** in Finder, enter `~/Library/Input Methods/yappy.app/Contents/Helpers/` and open **Uninstall yappy** there.

After confirmation, the uninstaller disables yappy’s keyboard input source, quits yappy, turns off Open at Login and moves the app to the Trash. For versions before 0.5.8, turn off Open at Login yourself first. Settings, dictionary rules, history and the downloaded model stay on your Mac. To remove transcripts too, use **Delete All** in History before uninstalling.

To list yappy in Peel, add `~/Library/Input Methods` under **Settings → General → App Folders**. Use yappy’s own uninstaller for keyboard and login cleanup.

## Updates and development

Right-click the dog and choose **Check for Updates…**, or enable automatic checks in Settings. [Sparkle](https://sparkle-project.org/) verifies the archive with yappy’s embedded Ed25519 public key before extraction. To verify a downloaded archive separately, check out its matching source and run `swift scripts/verify-update.swift appcast.xml /path/to/yappy-version.zip`.

Build in a logged-in graphical session with Xcode 26 or later, Swift 6.2 or newer, and a macOS 26+ SDK.

```sh
git clone https://github.com/rarecreaturesllc/yappy.git
cd yappy
./check.sh
```

`./build.sh` fetches pinned dependencies, generates the artwork, builds the app, ad hoc signs it, and verifies the extracted `.build/yappy.zip`. Use the signed GitHub release for normal use. Avoid registering a development copy over a running installation.

`./check.sh` also runs the system Samantha voice through the audio pipeline and exercises live preview and replay, sample conversion, stereo, short clips, shortcut gestures, live corrections, Return validation, deletion during writes, and native insertion into an AppKit editor. The input tests use an isolated sandbox and an anonymous text client. They leave the microphone and installed input source alone. See [Testing and releases](docs/RELEASING.md) for cross-app checks and publishing.

## Credits

The shortcut state machine adapts [Handy’s v0.10.3 transcription coordinator](https://github.com/cjpais/Handy/blob/bd77b22ee33231114da09aff91b37810b9d0e955/src-tauri/src/transcription_coordinator.rs). Handy also informed the short-audio padding and speech context choices. Its [MIT notice](ThirdParty/Handy-LICENSE.txt) ships in the app alongside FluidAudio and Sparkle licenses. [VoiceInk](https://github.com/beingpax/voiceink) inspired the native Mac workflow.
