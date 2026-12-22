import AppKit
import WebKit

@main @MainActor
enum FieldChecks {
  static func main() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    snapshots()
    typing()
    chat()
  }

  static func snapshots() {
    func snapshot(_ text: String, _ offset: Int, _ length: Int = 0) -> FieldSnapshot {
      FieldSnapshot(text, NSRange(location: offset, length: length))!
    }
    precondition(FieldSnapshot("cat", NSRange(location: 4, length: 0)) == nil)
    precondition(FieldSnapshot("cat", NSRange(location: 2, length: 2)) == nil)
    precondition(!snapshot("é", 0).same(as: snapshot("e\u{301}", 0)))

    // Evidence must be new. Formatting a web editor adds doesn't matter.
    func gained(_ text: String, _ before: FieldSnapshot?, _ after: String) -> Bool {
      FieldSnapshot.gained(text, before: before?.unselected, after: after)
    }
    precondition(gained("on my way", snapshot("", 0), "on my way"))
    precondition(gained("on my way", snapshot("\n", 0), "\u{200B}on\u{A0}my way\n"))
    precondition(gained("don't", snapshot("", 0), "don’t"))
    precondition(gained("go", snapshot("go", 2), "go go"))
    precondition(!gained("go", snapshot("go", 2), "go"))
    precondition(!gained("on my way", snapshot("", 0), "on my"))
    precondition(!gained("on my way", snapshot("Message", 0), "Message"))
    precondition(!gained(" ", snapshot("", 0), "  "))
    precondition(gained("dog", snapshot("dog cat", 0, 3), "dog cat"))
    precondition(!gained("dog", snapshot("dog cat", 0, 3), " cat"))
    precondition(!gained("on my way", snapshot("", 0), "on my way on my way"))
    precondition(gained("dog", nil, "a dog"))

    precondition(snapshot("", 0).spaced("Hello") == "Hello")
    precondition(snapshot("Hello", 5).spaced("there") == " there")
    precondition(snapshot("Hello ", 6).spaced("there") == "there")
    precondition(snapshot("Hello friend", 6).spaced("my") == "my ")
    precondition(snapshot("Hello", 5).spaced(", friend") == ", friend")
    precondition(snapshot("(", 1).spaced("aside") == "aside")
    precondition(snapshot("🐶", 2).spaced("dog") == " dog")
    precondition(snapshot("dog cat", 0, 3).spaced("bird") == "bird")
    print("Accessibility selection, new-text evidence and spacing checks passed")
  }

  static let phrase = "Café 👩‍👩‍👧‍👦 it's 100% done, naïve façade 🐶 " + String(repeating: "and so on ", count: 60)

  // Deliver the real events to a local view. Nothing is posted system-wide.
  static func send(_ events: [CGEvent], to view: NSResponder) {
    for event in events {
      let key = NSEvent(cgEvent: event)!
      key.type == .keyDown ? view.keyDown(with: key) : view.keyUp(with: key)
    }
  }

  static func typing() {
    let parts = Field.chunks(phrase)
    precondition(parts.allSatisfy { (1...20).contains($0.count) })
    precondition(parts.allSatisfy { !String(decoding: $0, as: UTF16.self).contains("\u{FFFD}") })
    precondition(String(decoding: parts.joined(), as: UTF16.self) == phrase)
    for unsafe in ["", "line\nbreak", "tab\tkey", "return\r", "separator\u{2028}"] {
      precondition(Field.events(typing: unsafe) == nil)
    }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .titled,
                          backing: .buffered, defer: false)
    let editor = NSTextView(frame: window.contentView!.bounds)
    window.contentView!.addSubview(editor)
    window.makeFirstResponder(editor)
    send(Field.events(typing: phrase)!, to: editor)
    precondition(editor.string == phrase, "typed \(editor.string.prefix(80))")
    print("Typed \(phrase.utf16.count) UTF-16 units into AppKit in \(parts.count) key presses")
  }

  // The whole point: words first, then exactly one Return that a web chat
  // accepts as a real send.
  static func chat() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .titled,
                          backing: .buffered, defer: false)
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: window.contentView!.bounds, configuration: configuration)
    window.contentView!.addSubview(web)
    func wait(_ seconds: Double, until done: () -> Bool) {
      let limit = Date().addingTimeInterval(seconds)
      while !done() && Date() < limit { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
    }
    func read(_ script: String) -> String {
      var value: String?
      web.evaluateJavaScript(script) { result, error in value = result.map { "\($0)" } ?? "\(String(describing: error))" }
      wait(5) { value != nil }
      return value ?? "timed out"
    }
    var html = try! String(contentsOfFile: "Tests/SuggestedPrompt.html", encoding: .utf8)
    html = html.replacingOccurrences(of: "location.hash === \"#chat\"", with: "true")
    for round in 1...10 {
      web.loadHTMLString(html, baseURL: nil)
      wait(10) { !web.isLoading && web.estimatedProgress == 1 }
      window.makeFirstResponder(web)
      _ = read("field.focus(); 'ok'")
      send(Field.events(typing: "test")! + Field.returnEvents()!, to: web)
      var report = ""
      wait(5) { report = read("report.textContent"); return report.contains("1 submissions") }
      precondition(report.hasPrefix("Passed"), "round \(round): \(report)")
    }
    print("10 of 10 web chat drafts typed and sent exactly once by Return")
  }
}
