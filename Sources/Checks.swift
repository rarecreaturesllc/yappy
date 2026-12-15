import AVFoundation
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
      save(
        Dashboard(session: session, history: sample, navigation: navigation, updates: nil)
          .clipShape(RoundedRectangle(cornerRadius: 24)),
        "docs/" + (page == .home ? "yap" : page.rawValue.lowercased()) + ".png")
    }
    save(
      Pup(template: true).frame(width: 22, height: 22),
      ".build/dog.png", 4)
    session.phase = .listening
    session.preview = "Let’s grab coffee tomorrow and walk the dogs before our first meeting."
    session.levels = (0..<28).map { abs(sin(Double($0) * 0.75) * cos(Double($0) * 0.24)) }
    save(Overlay(session: session), "docs/live.png")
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
    precondition(
      Session.clean("Um, this summer, uh, works.", removeFillers: true) == "this summer, works.")
    print("Gesture and cleanup checks passed")
    let capture = try await Capture()
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments.last!))
    let converter = try Resampler(file.processingFormat, capture.format)
    let reader = Task {
      var text = Transcript()
      var live = false
      for try await result in capture.module.results {
        if !result.isFinal { live = true }
        text.update(String(result.text.characters), final: result.isFinal)
      }
      return (text.text, live)
    }
    try await capture.analyzer.start(inputSequence: capture.pipe.stream)
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
    while file.framePosition < file.length {
      try file.read(into: b, frameCount: 2048)
      let converted = try converter.convert(b)
      capture.pipe.continuation.yield(AnalyzerInput(buffer: converted))
    }
    capture.stop()
    try await capture.analyzer.finalizeAndFinishThroughEndOfInput()
    let (text, live) = try await reader.value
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
