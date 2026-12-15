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
    save(Home(session: session).clipShape(RoundedRectangle(cornerRadius: 24)), "docs/yap.png")
    session.phase = .listening
    session.preview = "Let’s grab coffee tomorrow and walk the dogs before our first meeting."
    session.levels = (0..<28).map { abs(sin(Double($0) * 0.75) * cos(Double($0) * 0.24)) }
    save(Overlay(session: session), "docs/live.png")
  }

  func testAudio() async throws {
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
