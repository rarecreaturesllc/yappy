import AVFoundation
import FluidAudio
import Speech

enum VoiceError: LocalizedError {
  case microphone, language, device, audio, missing
  var errorDescription: String? {
    switch self {
    case .microphone:
      "Allow microphone access in System Settings → Privacy & Security → Microphone."
    case .language: "US English speech recognition is unavailable on this Mac."
    case .device: "No input available. Check your microphone in Sound settings."
    case .audio: "Audio was interrupted. Check your input and try again."
    case .missing: "Download Parakeet again or switch to Apple Speech."
    }
  }
}

struct Transcript {
  private var confirmed = ""
  private var partial = ""

  // A final segment can start later than its provisional version after a pause.
  mutating func update(_ words: String, final: Bool) {
    if final { confirmed += words }
    partial = final ? "" : words
  }
  var text: String { (confirmed + partial).trimmingCharacters(in: .whitespacesAndNewlines) }
}

actor SecondPass {
  private var model: AsrManager?
  func prepare(download: Bool, progress: ProgressHandler? = nil) async throws {
    if model != nil { return }
    if !download && !AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory()) {
      throw VoiceError.missing
    }
    let models: AsrModels
    if download {
      models = try await AsrModels.downloadAndLoad(version: .v3, progressHandler: progress)
    } else {
      models = try AsrModels.loadLocal(from: AsrModels.defaultCacheDirectory())
    }
    let manager = AsrManager()
    try await manager.loadModels(models)
    model = manager
  }
  func decode(_ samples: [Float]) async throws -> String {
    guard let model else { throw VoiceError.missing }
    var state = try TdtDecoderState()
    return try await model.transcribe(samples, decoderState: &state).text
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
  func unload() { model = nil }
}

// Each converter belongs to one serial audio tap and carries resampling state across buffers.
final class Resampler {
  let converter: AVAudioConverter
  init(_ source: AVAudioFormat, _ destination: AVAudioFormat) throws {
    guard let c = AVAudioConverter(from: source, to: destination) else { throw VoiceError.audio }
    converter = c
    c.primeMethod = .none
  }
  func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    let format = converter.outputFormat
    let count = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)
    guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count) + 32)
    else { throw VoiceError.audio }
    var supplied = false
    var error: NSError?
    let status = converter.convert(to: output, error: &error) { _, flag in
      if supplied {
        flag.pointee = .noDataNow
        return nil
      }
      supplied = true
      flag.pointee = .haveData
      return input
    }
    if status == .error { throw error ?? VoiceError.audio as NSError }
    return output
  }
}

// Preview runs independently. Its startup must never gate the microphone or Parakeet.
final class LivePreview {
  let analyzer: SpeechAnalyzer
  let module: SpeechTranscriber
  let format: AVAudioFormat

  init() async throws {
    guard SpeechTranscriber.isAvailable,
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: "en_US"))
    else { throw VoiceError.language }
    let speech = SpeechTranscriber(
      locale: locale, transcriptionOptions: [],
      reportingOptions: [.volatileResults], attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [speech]) {
      try await request.downloadAndInstall()
    }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [speech])
    else { throw VoiceError.language }
    self.format = format
    module = speech
    analyzer = SpeechAnalyzer(modules: [speech])
    try await analyzer.prepareToAnalyze(in: format)
  }

  func transcribe(
    _ buffers: AsyncStream<AVAudioPCMBuffer>,
    update: @escaping @Sendable (String, Bool) -> Void
  ) async throws -> String {
    let pipe = AsyncStream<AnalyzerInput>.makeStream()
    let reader = Task {
      var transcript = Transcript()
      for try await result in module.results {
        try Task.checkCancellation()
        transcript.update(String(result.text.characters), final: result.isFinal)
        update(transcript.text, result.isFinal)
      }
      return transcript.text
    }
    do {
      try await analyzer.start(inputSequence: pipe.stream)
      let converter = try Resampler(Capture.format, format)
      for await buffer in buffers {
        try Task.checkCancellation()
        let converted = try converter.convert(buffer)
        if converted.frameLength > 0 { pipe.continuation.yield(AnalyzerInput(buffer: converted)) }
      }
      try Task.checkCancellation()
      pipe.continuation.finish()
      try await analyzer.finalizeAndFinishThroughEndOfInput()
      return try await reader.value
    } catch {
      pipe.continuation.finish()
      reader.cancel()
      await analyzer.cancelAndFinishNow()
      throw error
    }
  }
}

final class Capture {
  static let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
  let engine = AVAudioEngine()
  let pipe = AsyncStream<AVAudioPCMBuffer>.makeStream()
  private var tapped = false
  private var samples = [Float]()
  private var failed = false
  private let lock = NSLock()

  @MainActor func start(level: @escaping @Sendable (Double) -> Void) throws {
    let node = engine.inputNode
    let source = node.outputFormat(forBus: 0)
    guard source.sampleRate > 0, source.channelCount > 0 else { throw VoiceError.device }
    let converter = try Resampler(source, Self.format)
    node.installTap(onBus: 0, bufferSize: 1024, format: nil, block: makeTap(converter, level))
    tapped = true
    try engine.start()
  }

  // Construct this callback outside MainActor. AVAudioEngine calls it on its tap thread.
  private func makeTap(
    _ converter: Resampler, _ level: @escaping @Sendable (Double) -> Void
  ) -> AVAudioNodeTapBlock {
    { [weak self] input, _ in
      guard let self else { return }
      do {
        try append(converter.convert(input))
        if let channel = input.floatChannelData?[0] {
          var peak: Float = 0
          for i in stride(from: 0, to: Int(input.frameLength), by: 8) {
            peak = max(peak, abs(channel[i]))
          }
          level(min(1, sqrt(Double(peak) * 2)))
        }
      } catch {
        lock.withLock { self.failed = true }
        level(-1)
      }
    }
  }

  func append(_ buffer: AVAudioPCMBuffer) throws {
    guard buffer.frameLength > 0 else { return }
    guard let channel = buffer.floatChannelData?[0] else { throw VoiceError.audio }
    lock.withLock {
      samples.append(
        contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
    pipe.continuation.yield(buffer)
  }

  @MainActor func stop() {
    if tapped {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      tapped = false
    }
    pipe.continuation.finish()
  }

  func audio() throws -> [Float] {
    try lock.withLock {
      if failed { throw VoiceError.audio }
      return samples
    }
  }
}
