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

  func testLiveEdits() throws {
    testRecorderPosition()
    for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
      precondition(ReturnKey.isPlainReturn(UInt16(code), []))
      precondition(ReturnKey.isPlainReturn(UInt16(code), [.numericPad, .capsLock]))
      for flag: NSEvent.ModifierFlags in [.shift, .command, .control, .option] {
        precondition(!ReturnKey.isPlainReturn(UInt16(code), flag))
      }
    }
    precondition(!ReturnKey.isPlainReturn(UInt16(kVK_Space), []))
    precondition(!ReturnKey.supports("com.apple.Safari"))
    precondition(!ReturnKey.supports("com.apple.Safari.WebApp.Test"))
    precondition(!ReturnKey.supports(Insertion.identifier))
    precondition(ReturnKey.supports("test.editor"))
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
