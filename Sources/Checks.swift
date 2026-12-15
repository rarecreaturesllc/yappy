import AVFoundation
import Carbon.HIToolbox
import InputBridge
import InputMethodKit
import Speech
import SwiftUI

extension App {
  func render() {
    func save<V: View>(_ view: V, _ file: String, _ scale: CGFloat = 2) {
      let renderer = ImageRenderer(content: view)
      renderer.scale = scale
      let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(
        using: .png, properties: [:])!
      try! png.write(to: URL(fileURLWithPath: file))
    }
    save(Icon(), ".build/icon.png", 1)
    let id = UUID().uuidString
    let dir = URL.temporaryDirectory.appending(path: id)
    let defaults = UserDefaults(suiteName: id)!
    defer {
      defaults.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: dir)
    }
    let sample = History(directory: dir, defaults: defaults)
    session.prepared = true
    for page in Page.allCases {
      navigation.page = page
      let dashboard = Dashboard(
        session: session, history: sample, navigation: navigation, updates: nil
      )
      .clipShape(RoundedRectangle(cornerRadius: 24))
      let name = page == .home ? "yappy" : page.rawValue.lowercased()
      save(dashboard.environment(\.colorScheme, .light), "docs/\(name).png")
      save(dashboard.environment(\.colorScheme, .dark), ".build/\(name)-dark.png")
    }
    save(
      Pup(template: true).frame(width: 22, height: 22),
      ".build/dog.png", 4)
    session.phase = .listening
    session.preview = "Let’s grab coffee tomorrow and walk the dogs before our first meeting."
    session.levels = (0..<28).map { abs(sin(Double($0) * 0.75) * cos(Double($0) * 0.24)) }
    save(Overlay(session: session).environment(\.colorScheme, .light), "docs/live.png")
    save(Overlay(session: session).environment(\.colorScheme, .dark), ".build/live-dark.png")
  }

  func testAudio() async throws {
    try testHistory()
    var key = GestureState()
    precondition(key.handle(down: true, phase: .ready, hold: false) == .start)
    precondition(key.handle(down: true, phase: .listening, hold: false) == .none)
    precondition(key.handle(down: false, phase: .listening, hold: false) == .none)
    precondition(key.handle(down: true, phase: .listening, hold: false) == .finish)
    precondition(key.handle(down: false, phase: .finishing, hold: false) == .none)
    precondition(key.handle(down: true, phase: .ready, hold: true) == .start)
    precondition(key.handle(down: false, phase: .listening, hold: true) == .finish)
    let originalClipboard = NSPasteboard.general.changeCount
    let result = try await Insertion.shared.deliver("Um, I, I said café.")
    precondition(result == .unavailable)
    precondition(NSPasteboard.general.changeCount == originalClipboard)
    print("Gesture and no-target clipboard checks passed")
    let capture = Capture()
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments.last!))
    let converter = try Resampler(file.processingFormat, Capture.format)
    let results = AsyncStream<Bool>.makeStream()
    let reader = Task {
      try await LivePreview().transcribe(capture.pipe.stream) { _, final in
        results.continuation.yield(final)
      }
    }
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
    while file.framePosition < file.length {
      try file.read(into: b, frameCount: 2048)
      let converted = try converter.convert(b)
      try capture.append(converted)
    }
    capture.stop()
    let audio = try capture.audio()
    precondition(audio.count > 16000)
    let text = try await reader.value
    results.continuation.finish()
    let live = await results.stream.contains(false)
    print("Live results", live, "Final", text)
    let words = text.lowercased()
    guard words.contains("tuesday"), live,
      words.components(separatedBy: "laptop").count == 2,
      words.components(separatedBy: "thank you").count == 2
    else { throw NoSpeech() }
  }
}

extension App {
  func testHistory() throws {
    let id = UUID().uuidString
    let dir = URL.temporaryDirectory.appending(path: id)
    let defaults = UserDefaults(suiteName: id)!
    defer {
      defaults.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: dir)
    }
    let store = History(directory: dir, defaults: defaults)
    let now = Date()
    precondition(store.retention == .day)
    for option in [Retention.day, .two, .week] {
      store.set(option)
      store.add("test", at: now)
      let end = now.addingTimeInterval(Double(option.rawValue) * 86400)
      store.expire(end.addingTimeInterval(-1))
      precondition(store.entries.count == 1)
      store.expire(end)
      precondition(store.entries.isEmpty)
    }
    store.set(.forever)
    store.add("before", at: now.addingTimeInterval(-9 * 86400))
    store.add("after")
    store.expire(.distantFuture)
    precondition(store.entries.count == 2)
    let reloaded = History(directory: dir, defaults: defaults)
    precondition(reloaded.entries.count == 2 && reloaded.retention == .forever)
    reloaded.set(.week)
    precondition(reloaded.entries.map(\.text) == ["after"])
    reloaded.clear()
    let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    precondition(files.isEmpty && reloaded.entries.isEmpty)
    reloaded.set(.off)
    reloaded.add("ignored")
    precondition(reloaded.entries.isEmpty)
    print("Retention, restart and disk deletion checks passed")
  }
}

private final class Editor: NSTextView {
  @objc func bundleIdentifier() -> String { "test.editor" }
}

extension App {
  func testInput() {
    func verify(_ ok: Bool, line: Int = #line) {
      guard ok else {
        print("Input validation failed at line", line)
        exit(4)
      }
    }
    guard let server = YapStartServer(), NSClassFromString("YapController") != nil else {
      print("IMKServer failed to initialize")
      exit(1)
    }
    if CommandLine.arguments.contains("--check-source") {
      guard let source = Insertion.source(),
        let prior = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
      else {
        print("Enable the installed input source before checking keyboard switching.")
        exit(4)
      }
      let selected = TISSelectInputSource(source) == noErr && Insertion.selected
      verify(TISSelectInputSource(prior) == noErr)
      verify(selected)
      print("Input source selection and restoration passed")
    }
    verify(!YapHasComposition(NSRange(location: NSNotFound, length: NSNotFound)))
    verify(!YapHasComposition(NSRange(location: 12, length: 0)))
    verify(YapHasComposition(NSRange(location: 0, length: 3)))
    let editor = Editor(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
    let proxy = YapTestClient(editor)
    defer { withExtendedLifetime(proxy) {} }
    guard let controller = YapController(server: server, delegate: nil, client: proxy) else {
      exit(2)
    }
    controller.activateServer(proxy)
    verify(YapController.active === controller)
    let before = NSPasteboard.general.changeCount
    editor.string = "Hello world"
    editor.setSelectedRange(NSRange(location: 6, length: 0))
    verify(controller.insert("dear ", into: "test.editor") == .sent)
    verify(editor.string == "Hello dear world")
    editor.setSelectedRange(NSRange(location: 6, length: 4))
    verify(controller.insert("🌍", into: "test.editor") == .sent)
    verify(editor.string == "Hello 🌍 world")
    verify(controller.insert("oops", into: "wrong.app") == .unavailable)
    verify(editor.string == "Hello 🌍 world")
    editor.string = ""
    for phrase in ["The blue bicycle is outside.", "The green train arrives at noon."] {
      verify(controller.insert(phrase, into: "test.editor") == .sent)
    }
    verify(editor.string == "The blue bicycle is outside. The green train arrives at noon.")
    for (left, phrase, expected) in [
      ("Hello", "world", "Hello world"), ("Hello ", "world", "Hello world"),
      ("Hello", " world", "Hello world"), ("Hi!", "Next", "Hi! Next"),
      ("Hi\n", "Next", "Hi\nNext"), ("Hi\t", "Next", "Hi\tNext"),
      ("Hi\u{a0}", "Next", "Hi\u{a0}Next"), ("Hello", ", yes", "Hello, yes"),
      ("(", "hello", "(hello"), ("well-", "known", "well-known"),
      ("Café.", "Encore", "Café. Encore"), ("🌍", "Hello", "🌍 Hello"),
    ] {
      editor.string = left
      editor.setSelectedRange(NSRange(location: left.utf16.count, length: 0))
      verify(controller.insert(phrase, into: "test.editor") == .sent)
      verify(editor.string == expected)
    }
    print("Consecutive dictation, whitespace and punctuation checks passed")
    for i in 0..<100 {
      let phrase = "Um, I, I said line \(i) — café"
      editor.string = "a b"
      editor.setSelectedRange(NSRange(location: 1, length: 1))
      verify(controller.insert(phrase, into: "test.editor") == .sent)
      verify(editor.string == "a" + phrase + "b")
    }
    editor.setMarkedText(
      "ongoing", selectedRange: NSRange(location: 0, length: 1),
      replacementRange: NSRange(location: 0, length: 1))
    verify(controller.insert("oops", into: "test.editor") == .unavailable)
    verify(NSPasteboard.general.changeCount == before)
    controller.deactivateServer(proxy)
    verify(YapController.active == nil)
    verify(controller.insert("oops", into: "test.editor") == .unavailable)
    print("IMK server, controller, caret, replacement, Unicode, target and clipboard checks passed")
  }
}
