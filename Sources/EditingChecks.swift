import AVFoundation
import AppKit
import Carbon.HIToolbox

extension App {
  private func testRecorderPosition() {
    let key = UUID().uuidString
    let defaults = UserDefaults(suiteName: key)!
    defer { defaults.removePersistentDomain(forName: key) }
    let size = CGSize(width: 414, height: 174)
    let position = RecorderPosition(
      visible: CGRect(x: -1414, y: 20, width: 1414, height: 974), size: size)
    precondition(position.origin(defaults: defaults) == CGPoint(x: -914, y: 44))
    position.save(CGPoint(x: -1164, y: 420), defaults: defaults)
    precondition(position.origin(defaults: defaults) == CGPoint(x: -1164, y: 420))
    let smaller = RecorderPosition(
      visible: CGRect(x: 0, y: 0, width: 1214, height: 774), size: size)
    precondition(smaller.origin(defaults: defaults) == CGPoint(x: 200, y: 300))
    position.save(CGPoint(x: -5000, y: 5000), defaults: defaults)
    precondition(position.origin(defaults: defaults) == CGPoint(x: -1414, y: 820))
    defaults.set(true, forKey: "top")
    precondition(position.origin(defaults: defaults) == CGPoint(x: -914, y: 796))
  }

  func testRecorderTyping() async throws {
    try await checkRecorderFocus(typing: true, early: true)
    try await checkRecorderFocus(typing: true)
    try await checkRecorderFocus(typing: false)
  }

  private func checkRecorderFocus(typing: Bool, early: Bool = false) async throws {
    let recorder = Session()
    let panel = RecorderPanel(session: recorder)
    var connections = 0
    // Exercise the local fallback when the blank field cannot connect.
    panel.inputReady = { early || recorder.hasDraftForReturn }
    panel.connectReturn = { session in
      precondition(session.returnPending && !NSApp.isActive && !panel.isKeyWindow && panel.isVisible)
      precondition(Insertion.shared.recordingTargetIsCurrent)
      connections += 1
      session.returnPending = false
      session.returnArmed = true
    }
    panel.alphaValue = 0
    panel.ignoresMouseEvents = true
    defer { panel.connectReturn = { _ in }; recorder.cancel(); panel.orderOut(nil) }
    guard let destination = Insertion.shared.captureTarget(),
      Insertion.shared.recordingTargetIsCurrent else {
      print("Recorder typing check skipped without a foreground destination")
      return
    }
    let eligible = ReturnKey.canPrepare
    precondition(!recorder.hasDraftForReturn)
    recorder.phase = .preparing
    panel.orderFrontRegardless()
    recorder.phase = .listening
    if early && eligible {
      for _ in 0..<50 where !recorder.returnArmed { try await Task.sleep(for: .milliseconds(10)) }
      precondition(connections == 1 && recorder.returnArmed && !recorder.hasDraftForReturn)
      for key in "test" {
        precondition(ReturnKey.edit(recorder, key: 0, characters: String(key), flags: []))
      }
      precondition(recorder.preview == "test" && !panel.isKeyWindow && recorder.returnArmed)
      print("Connected before typing and retained all four letters")
      return
    }
    for _ in 0..<50 {
      if panel.isKeyWindow, let editor = panel.firstResponder as? DictationTextView {
        precondition(NSWorkspace.shared.frontmostApplication == destination)
        if typing {
          var expected = ""
          for (letter, code) in [("t", kVK_ANSI_T), ("e", kVK_ANSI_E), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T)] {
            precondition(panel.isKeyWindow && panel.firstResponder === editor && connections == 0)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
              timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: letter,
              charactersIgnoringModifiers: letter, isARepeat: false, keyCode: UInt16(code))
            else { fatalError("Could not construct local editor event") }
            panel.sendEvent(event)
            expected += letter
            precondition(recorder.preview == expected && recorder.hasDraftForReturn)
            try await Task.sleep(for: .milliseconds(180))
          }
          precondition(panel.isKeyWindow && recorder.preview == "test" && connections == 0)
          editor.selectAll(nil)
          editor.insertText("Typed first", replacementRange: editor.selectedRange())
          precondition(recorder.preview == "Typed first")
        } else {
          recorder.receivePreview("Spoken before typing")
        }
        if eligible {
          for _ in 0..<110 where !recorder.returnArmed { try await Task.sleep(for: .milliseconds(10)) }
          guard connections == 1, recorder.returnArmed else {
            throw NSError(domain: "Missing Return connection after first draft", code: 2)
          }
          print("Return handoff kept the recorder visible and released keyboard focus")
        }
        recorder.endEditing()
        recorder.phase = .finishing
        try await Task.sleep(for: .milliseconds(35))
        precondition(panel.isVisible && !panel.isKeyWindow && NSWorkspace.shared.frontmostApplication == destination)
        precondition(editor.window === panel)
        print("Recorder took typing focus and returned it with the original app still frontmost")
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(domain: "Recorder did not focus the empty transcript", code: 1)
  }

  private func testTypedReturn() {
    for expected in [Insertion.Outcome.inserted, .uncertain, .focusChanged] {
      let recorder = Session(capture: Capture(preview: false))
      recorder.phase = .listening
      recorder.editPreview("Typed")
      recorder.returnArmed = true
      precondition(ReturnKey.edit(recorder, key: UInt16(kVK_ANSI_A), characters: "a", flags: []))
      precondition(ReturnKey.edit(recorder, key: UInt16(kVK_Delete), characters: nil, flags: []))
      precondition(recorder.returnArmed && recorder.preview == "Typed")
      var inserts = 0
      let submit = recorder.finishWithReturn { value in
        precondition(value == "Typed")
        inserts += 1
        return expected
      }
      precondition(inserts == 1 && submit == (expected == .inserted))
      precondition(!recorder.finishWithReturn { _ in fatalError("Repeated submission") })
      recorder.cancel()
    }
    print("Silent typed Return submitted once only after verified insertion")
  }

  func testDictionary() {
    PersonalDictionary.check()
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let dictionary = PersonalDictionary(directory: directory)
    let recorder = Session(dictionary: dictionary)
    let chosen = UserDefaults.standard.object(forKey: Session.suggestions)
    defer { UserDefaults.standard.set(chosen, forKey: Session.suggestions) }
    UserDefaults.standard.set(false, forKey: Session.suggestions)
    recorder.phase = .listening
    recorder.receivePreview("Call kay lee.")
    recorder.editPreview("Call Kayleigh.")
    precondition(recorder.correction == nil, "Suggestions are off unless turned on")
    recorder.cancel()
    UserDefaults.standard.set(true, forKey: Session.suggestions)
    recorder.phase = .listening
    recorder.editPreview("I typed kay lee.")
    precondition(recorder.correction == nil)
    recorder.receivePreview("Call kay lee tomorrow.")
    recorder.editPreview("I typed kay lee. Call K tomorrow.")
    let stale = recorder.correction!
    recorder.editPreview("I typed kay lee. Call Kayleigh tomorrow.")
    recorder.remember(stale)
    precondition(dictionary.rules.isEmpty)
    let pair = recorder.correction!
    precondition(pair.original == "kay lee" && pair.replacement == "Kayleigh")
    recorder.remember(pair)
    precondition(recorder.correction == nil && dictionary.rules.count == 1)
    recorder.editPreview("I typed kay lee. Call Kayleigh Tomorrow.")
    precondition(recorder.correction?.original == "tomorrow")
    recorder.editPreview("I typed kay lee. Call Kayleigh tomorrow.")
    precondition(recorder.correction == nil)
    recorder.receivePreview("Ask KAY LEE!")
    let expected = "I typed kay lee. Call Kayleigh tomorrow. Ask Kayleigh!"
    precondition(recorder.preview == expected && recorder.finalText("Ask kay lee!") == expected)
    precondition(recorder.finalText("") == expected)
    recorder.cancel()
    precondition(recorder.correction == nil && recorder.correctionMessage == nil)
    precondition(Correction(from: "Call Alex", to: "Call Alex now") == nil)
    precondition(Correction(from: "Call Alex", to: "Call") == nil)
    precondition(Correction(from: "Call Alex", to: "Call Alex.") == nil)
    precondition(Correction(from: "🐕 yappy.", to: "🐕 Yappy.")?.replacement == "Yappy")
    print("Personal dictionary, live corrections, literal edits and final recognition passed")
  }

  func testLiveEdits() throws {
    testDictionary()
    testTypedReturn()
    testRecorderPosition()
    for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
      precondition(ReturnKey.isPlainReturn(UInt16(code), []))
      precondition(ReturnKey.isPlainReturn(UInt16(code), [.numericPad, .capsLock]))
      for flag: NSEvent.ModifierFlags in [.shift, .command, .control, .option] {
        precondition(!ReturnKey.isPlainReturn(UInt16(code), flag))
      }
    }
    precondition(!ReturnKey.isPlainReturn(UInt16(kVK_Space), []))
    // Exercise the browser filter even on machines without Chrome installed.
    let browsers: Set<String> = ["com.google.chrome", "org.mozilla.firefox", "com.google.chrome.app.test"]
    precondition(ReturnKey.supports("com.google.Chrome", browsers: browsers))
    precondition(!ReturnKey.supports("com.google.Chrome.app.test", browsers: browsers))
    precondition(!ReturnKey.supports("org.mozilla.firefox", browsers: browsers))
    precondition(!ReturnKey.supports("com.apple.Safari"))
    precondition(!ReturnKey.supports("com.apple.Safari.WebApp.Test"))
    precondition(!ReturnKey.supports(Insertion.identifier))
    precondition(ReturnKey.supports("test.editor"))
    precondition(ReturnKey.printable("A", flags: .shift) == "A")
    precondition(ReturnKey.printable(" ", flags: []) == " ")
    precondition(ReturnKey.printable("v", flags: .command) == nil)
    precondition(ReturnKey.printable("\r", flags: []) == nil)
    precondition(ReturnKey.printable("↑", flags: .function) == nil)
    let typed = Session()
    let token = typed.prepareStart(secure: false)!
    typed.editPreview("Already typed")
    typed.complete()
    precondition(typed.phase == .preparing && typed.hasEdits)
    typed.startFailed(VoiceError.device, token: token)
    precondition(typed.preview == "Already typed" && typed.phase == .retry)
    typed.cancel()
    typed.phase = .listening
    let blank = DictationTextView(frame: NSRect(x: 0, y: 0, width: 354, height: 42))
    blank.session = typed
    blank.insertText("Café", replacementRange: blank.selectedRange())
    precondition(typed.preview == "Café" && typed.hasEdits)
    typed.receivePreview("tomorrow")
    precondition(typed.preview == "Café tomorrow")
    typed.cancel()
    var draft = DictationDraft()
    draft.recognize("Meet at five")
    precondition(draft.edit("Meet at "))
    precondition(!draft.edit("Meet at six"))
    draft.recognize("on Friday")
    precondition(draft.text == "Meet at six on Friday")
    precondition(!draft.edit("Dinner at six on Friday"))
    draft.recognize("on Friday night")
    precondition(draft.text == "Dinner at six on Friday night")
    precondition(draft.joining("on Friday night.") == "Dinner at six on Friday night.")
    precondition(draft.edit(""))
    precondition(draft.edited && draft.joining("").isEmpty)
    draft.recognize("Try again")
    precondition(draft.text == "Try again")
    precondition(draft.edit("Good morning"))
    precondition(draft.joining(", world!") == "Good morning, world!")
    precondition(!draft.edit("Call ("))
    precondition(draft.joining("Sam)") == "Call (Sam)")
    precondition(!draft.edit("go"))
    draft.recognize("go")
    precondition(draft.text == "go go")
    precondition(draft.edit("go", replacing: NSRange(location: 2, length: 3)))
    draft.recognize("home")
    precondition(draft.text == "go home")

    // Both recognizers must forget the old PCM. Nobody opens an audio device.
    let capture = Capture()
    let first = capture.pipe.stream
    func tone(_ value: Float) throws {
      let b = AVAudioPCMBuffer(pcmFormat: Capture.format, frameCapacity: 2400)!
      b.frameLength = b.frameCapacity
      for i in 0..<Int(b.frameLength) {
        b.floatChannelData![0][i] = i.isMultiple(of: 2) ? value : -value
      }
      try capture.append(b)
    }
    try tone(0.8)
    capture.continueAfterEdit()
    let cleared = try capture.audio()
    precondition(cleared.isEmpty)
    try tone(0.1)
    capture.stop()
    let tail = try capture.audio()
    precondition(!tail.isEmpty && tail.allSatisfy { abs($0) < 0.2 })
    withExtendedLifetime(first) {}

    let session = Session()
    precondition(!session.returnArmed)
    precondition(!session.finishWithReturn { _ in fatalError("Unarmed Return") })
    session.prepared = false
    session.phase = .listening
    session.receivePreview("Meet at noon")
    let editor = DictationTextView(frame: NSRect(x: 0, y: 0, width: 354, height: 42))
    editor.session = session
    editor.show(session.preview)
    precondition(editor.needsPanelToBecomeKey && editor.string == "Meet at noon")
    precondition(!session.hasEdits)
    editor.deleteBackward(nil)
    precondition(session.preview == "Meet at noo" && session.hasEdits)
    editor.setSelectedRange(NSRange(location: 8, length: 3))
    editor.insertText("six", replacementRange: editor.selectedRange())
    precondition(session.preview == "Meet at six")
    session.receivePreview("on Tuesday")
    editor.show(session.preview)
    precondition(editor.string == "Meet at six on Tuesday")
    editor.selectAll(nil)
    editor.deleteBackward(nil)
    precondition(session.hasEdits && session.preview.isEmpty)
    session.receivePreview("🐶 café")
    editor.show(session.preview)
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.deleteBackward(nil)
    precondition(session.preview == " café")
    session.cancel()
    precondition(!session.hasEdits && session.preview.isEmpty)
    session.editPreview("late")
    session.receivePreview("late")
    precondition(session.preview.isEmpty)
    print("Backspace, selection, replacement, clear, Unicode and fresh audio after edits passed")
  }
}
