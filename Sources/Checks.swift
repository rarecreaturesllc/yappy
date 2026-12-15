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
    session.inputReady = true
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
    session.startedAt = Date().addingTimeInterval(-8)
    session.meter.levels = (0..<28).map { abs(sin(Double($0) * 0.75) * cos(Double($0) * 0.24)) }
    save(Overlay(session: session).environment(\.colorScheme, .light), "docs/live.png")
    save(Overlay(session: session).environment(\.colorScheme, .dark), ".build/live-dark.png")
  }

  func testGestures() {
    var key = GestureState()
    func edge(
      _ pressed: Bool, _ phase: Phase, _ mode: GestureState.Mode, _ ms: Int,
      _ expected: GestureState.Action, line: Int = #line
    ) {
      let action = key.handle(down: pressed, phase: phase, mode: mode, at: Double(ms) / 1000)
      precondition(action == expected, "Shortcut edge failed at line \(line)")
    }
    edge(true, .ready, .toggle, 0, .start)
    edge(true, .listening, .toggle, 5, .none)
    edge(false, .listening, .toggle, 10, .none)
    edge(true, .listening, .toggle, 15, .none)
    edge(false, .listening, .toggle, 18, .none)
    edge(true, .listening, .toggle, 120, .finish)
    edge(false, .finishing, .toggle, 130, .none)
    edge(true, .ready, .hold, 220, .start)
    edge(false, .listening, .hold, 230, .finish)
    // Auto: tap, then tap to send. Longer presses send on release.
    edge(true, .ready, .auto, 340, .start)
    edge(false, .listening, .auto, 580, .none)
    edge(true, .listening, .auto, 680, .finish)
    edge(false, .finishing, .auto, 770, .none)
    edge(true, .ready, .auto, 900, .start)
    edge(false, .listening, .auto, 1350, .finish)
    // The previous result is still being inserted.
    edge(true, .finishing, .toggle, 1500, .none)
    edge(false, .finishing, .toggle, 1600, .none)
    precondition(key.pending && key.resume(at: 1.62))
    edge(true, .listening, .toggle, 2000, .finish)
    edge(false, .finishing, .toggle, 2050, .none)
    edge(true, .finishing, .toggle, 2100, .none)
    edge(false, .finishing, .toggle, 2150, .none)
    edge(true, .finishing, .toggle, 2200, .none)
    edge(false, .finishing, .toggle, 2250, .none)
    precondition(!key.resume(at: 2.3))
    edge(true, .finishing, .hold, 2400, .none)
    edge(false, .finishing, .hold, 2700, .none)
    precondition(!key.resume(at: 2.8))
    edge(true, .finishing, .hold, 2800, .none)
    precondition(key.resume(at: 2.9))
    edge(false, .listening, .hold, 3050, .finish)
    edge(true, .finishing, .toggle, 3250, .none)
    edge(false, .finishing, .toggle, 3450, .none)
    precondition(!key.resume(at: 7.0))
    edge(true, .finishing, .auto, 7200, .none)
    key.reset()
    precondition(!key.resume(at: 7.4))
    edge(false, .ready, .auto, 7500, .none)
    edge(true, .ready, .hold, 7950, .start)
    key.reset(releaseKey: true)
    edge(true, .ready, .hold, 8050, .start)
    edge(false, .preparing, .hold, 8150, .finish)
    print("Toggle, hold, auto, pending presses, timeout and cancellation passed")
  }

  func testAudio() async throws {
    try testHistory()
    testGestures()
    try AudioChecks.run()
    let originalClipboard = NSPasteboard.general.changeCount
    let result = try await Insertion.shared.deliver("Um, I, I said café.")
    precondition(result == .unavailable)
    precondition(NSPasteboard.general.changeCount == originalClipboard)
    print("Gesture and no-target clipboard checks passed")
    let capture = Capture()
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments.last!))
    let results = AsyncStream<Bool>.makeStream()
    let reader = Task {
      try await LivePreview().transcribe(capture.pipe.stream) { _, final in
        results.continuation.yield(final)
      }
    }
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
    while file.framePosition < file.length {
      try file.read(into: b, frameCount: 2048)
      try capture.append(b)
    }
    capture.stop()
    let audio = try capture.audio()
    precondition(audio.count > 16000)
    let text = try await reader.value
    results.continuation.finish()
    let live = await results.stream.contains(false)
    print("Apple Speech emitted live results", live)
    let words = text.lowercased()
    guard words.contains("tuesday"), live,
      words.components(separatedBy: "laptop").count == 2,
      words.components(separatedBy: "thank you").count == 2
    else { throw NoSpeech() }
    try await AudioChecks.replay(audio)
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
    store.flush()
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
    reloaded.set(.forever)
    for index in 0..<100 { reloaded.add("Pending \(index)") }
    reloaded.clear()
    reloaded.flush()
    let pendingSession = Session()
    pendingSession.history = reloaded
    let staged = reloaded.add("Pending insert")
    pendingSession.stageForInsertion("Pending insert", entryID: staged)
    precondition(pendingSession.phase == .retry && !pendingSession.preview.isEmpty)
    reloaded.clear()
    precondition(pendingSession.phase == .ready && pendingSession.preview.isEmpty)
    let afterClear = History(directory: dir, defaults: defaults)
    precondition(afterClear.entries.isEmpty && afterClear.problem == nil)
    reloaded.add("Remove when turned off")
    reloaded.set(.off)
    reloaded.flush()
    let afterOff = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    precondition(afterOff.isEmpty)
    let file = dir.appending(path: "transcripts.json")
    let damaged = Data("{Bad JSON}".utf8)
    defaults.set(0, forKey: "retention")
    try damaged.write(to: file)
    let unreadable = History(directory: dir, defaults: defaults)
    precondition(unreadable.problem != nil)
    unreadable.add("Must not replace an unreadable file")
    unreadable.flush()
    let preserved = try Data(contentsOf: file)
    precondition(preserved == damaged)
    unreadable.clear()
    precondition(unreadable.problem == nil && !FileManager.default.fileExists(atPath: file.path))
    print("Retention, restart, unreadable history and concurrent deletion checks passed")
  }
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
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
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
    verify(controller.insert("no", into: "test.editor", whileCurrent: { false }) == .blocked)
    verify(controller.insert("", into: "test.editor") == .unavailable)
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
      ("A\u{202f}", "B", "A\u{202f}B"), ("Ready.\r\n", "Okay", "Ready.\r\nOkay"),
      ("Title", "…", "Title…"), ("“", "Welcome", "“Welcome"), ("@", "yappy", "@yappy"),
      ("e\u{301}", "clair", "e\u{301} clair"), ("One", "🌱", "One 🌱"),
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
    verify(controller.insert("oops", into: "test.editor") == .blocked)
    verify(NSPasteboard.general.changeCount == before)
    controller.deactivateServer(proxy)
    verify(YapController.active == nil)
    verify(controller.recognizedEvents(proxy) == 0)
    verify(controller.insert("oops", into: "test.editor") == .unavailable)
    print("IMK server, controller, caret, replacement, Unicode, target and clipboard checks passed")
  }
}
