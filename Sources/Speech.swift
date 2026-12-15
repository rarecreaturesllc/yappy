import AVFoundation
import Accelerate
import FluidAudio
import Speech
import Synchronization

enum VoiceError: LocalizedError {
  case microphone, language, device, audio, missing
  var errorDescription: String? {
    switch self {
    case .microphone:
      "Allow microphone access in System Settings → Privacy & Security → Microphone."
    case .language: "US English speech recognition is unavailable on this Mac."
    case .device: "No input available. Check your microphone in Sound settings."
    case .audio: "Audio was interrupted. Check your input and try again."
    case .missing: "Download Parakeet V3 again to resume dictation."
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

enum DictationAudio {
  static let rate = ASRConstants.sampleRate

  // Keep the 450 ms of context used by Handy's offline detector. This only
  // removes near-digital silence at the edges. Never splice out a spoken pause.
  static func utterance(_ samples: [Float]) -> [Float] {
    let frame = rate / 50  // 20 ms
    let context = rate * 450 / 1000
    return samples.withUnsafeBufferPointer { pcm in
      guard let start = pcm.baseAddress, pcm.count >= 3 * frame else { return [] }
      func active(_ index: Int) -> Bool {
        var low: Float = 0
        var high: Float = 0
        vDSP_minv(start + index, 1, &low, vDSP_Length(frame))
        vDSP_maxv(start + index, 1, &high, vDSP_Length(frame))
        // Ignore a constant offset and one bit of 16-bit dither, even on a muted input.
        return high - low > 2.0 / 32_768
      }
      var first = 0
      var end = pcm.count
      while first + frame <= end && !active(first) { first += frame }
      while end - frame >= first && !active(end - frame) { end -= frame }
      guard end - first >= 3 * frame else { return [] }
      let range = max(0, first - context)..<min(pcm.count, end + context)
      return range.count == samples.count ? samples : Array(pcm[range])
    }
  }

  // FluidAudio rejects less than 300 ms. Like Handy, pad very short utterances
  // in memory, never by leaving the microphone open after the stop gesture.
  static func modelInput(_ samples: [Float]) -> [Float] {
    guard !samples.isEmpty, samples.count < rate else { return samples }
    var padded = samples
    padded.append(contentsOf: repeatElement(0, count: rate * 5 / 4 - samples.count))
    return padded
  }
}

actor SecondPass {
  private var model: AsrManager?
  func prepare(download: Bool, progress: ProgressHandler? = nil) async throws {
    try Task.checkCancellation()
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
    try Task.checkCancellation()
    model = AsrManager(models: models)
  }
  func decode(_ samples: [Float]) async throws -> String {
    try Task.checkCancellation()
    guard let model else { throw VoiceError.missing }
    guard !samples.isEmpty else { return "" }
    var state = try TdtDecoderState()
    let result = try await model.transcribe(
      DictationAudio.modelInput(samples), decoderState: &state)
    try Task.checkCancellation()
    return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  func unload() async {
    let loaded = model
    model = nil
    await loaded?.cleanup()
  }
}

// Each converter belongs to one serial audio tap and carries resampling state across buffers.
final class Resampler {
  private let converter: AVAudioConverter
  private var scratch: AVAudioPCMBuffer?

  init(_ source: AVAudioFormat, _ destination: AVAudioFormat) throws {
    guard let c = AVAudioConverter(from: source, to: destination) else { throw VoiceError.audio }
    converter = c
    c.primeMethod = .none
    if source.sampleRate != destination.sampleRate {
      c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
    }
    // Without downmix AVAudioConverter can silently discard the second microphone channel.
    if source.channelCount > 1 && destination.channelCount == 1 { c.downmix = true }
  }

  func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    guard input.format == converter.inputFormat else { throw VoiceError.audio }
    let format = converter.outputFormat
    let count = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)
    guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(count) + 32)
    else { throw VoiceError.audio }
    var cursor: AVAudioFrameCount = 0
    var error: NSError?
    let status = converter.convert(to: output, error: &error) { requested, flag in
      let remaining = input.frameLength - cursor
      guard remaining > 0, requested > 0 else {
        flag.pointee = .noDataNow
        return nil
      }
      flag.pointee = .haveData
      if cursor == 0 && requested >= remaining {
        cursor = remaining
        return input
      }
      // A 100 ms tap at 48 kHz can exceed a single 4,096-frame request. Supplying
      // it all at once can leave the converter reading a reused tap buffer later.
      let frames = min(remaining, requested)
      if (scratch?.frameCapacity ?? 0) < frames {
        scratch = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: frames)
      }
      guard let scratch else {
        flag.pointee = .noDataNow
        return nil
      }
      scratch.frameLength = frames
      let source = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
      let target = UnsafeMutableAudioBufferListPointer(scratch.mutableAudioBufferList)
      let stride = Int(input.format.streamDescription.pointee.mBytesPerFrame)
      for channel in source.indices {
        guard let src = source[channel].mData, let dst = target[channel].mData else {
          flag.pointee = .noDataNow
          return nil
        }
        dst.copyMemory(from: src + Int(cursor) * stride, byteCount: Int(frames) * stride)
      }
      cursor += frames
      return scratch
    }
    if status == .error || cursor != input.frameLength {
      throw error ?? VoiceError.audio as NSError
    }
    return output
  }
}

// Preview runs independently. Its startup must never gate the microphone or Parakeet.
final class LivePreview {
  let analyzer: SpeechAnalyzer
  let module: SpeechTranscriber
  let format: AVAudioFormat

  init() async throws {
    try Task.checkCancellation()
    guard SpeechTranscriber.isAvailable,
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: "en_US"))
    else { throw VoiceError.language }
    let speech = SpeechTranscriber(
      locale: locale, transcriptionOptions: [],
      reportingOptions: [.volatileResults], attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [speech]) {
      try Task.checkCancellation()
      try await request.downloadAndInstall()
    }
    try Task.checkCancellation()
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [speech])
    else { throw VoiceError.language }
    self.format = format
    module = speech
    analyzer = SpeechAnalyzer(modules: [speech])
    try await analyzer.prepareToAnalyze(in: format)
  }

  // With live text off, replay the single retained recording only if Parakeet
  // fails. Queue small offsets, not a second copy of a five-minute recording.
  func transcribe(_ samples: [Float]) async throws -> String {
    let chunk = DictationAudio.rate / 2
    let offsets = AsyncStream<Int> { continuation in
      for index in stride(from: 0, to: samples.count, by: chunk) { continuation.yield(index) }
      continuation.finish()
    }
    let buffers = offsets.map { index -> AVAudioPCMBuffer in
      try Task.checkCancellation()
      let count = min(chunk, samples.count - index)
      guard
        let buffer = AVAudioPCMBuffer(
          pcmFormat: Capture.format, frameCapacity: AVAudioFrameCount(count)),
        let channel = buffer.floatChannelData?[0]
      else { throw VoiceError.audio }
      buffer.frameLength = AVAudioFrameCount(count)
      try samples.withUnsafeBufferPointer { pcm in
        guard let first = pcm.baseAddress else { throw VoiceError.audio }
        channel.update(from: first + index, count: count)
      }
      return buffer
    }
    return try await transcribe(buffers) { _, _ in }
  }

  func transcribe<Buffers: AsyncSequence & Sendable>(
    _ buffers: Buffers,
    update: @escaping @Sendable (String, Bool) -> Void
  ) async throws -> String where Buffers.Element == AVAudioPCMBuffer {
    let converter = Mutex(try Resampler(Capture.format, format))
    let inputs = buffers.compactMap { buffer -> AnalyzerInput? in
      try Task.checkCancellation()
      let converted = try converter.withLock { try $0.convert(buffer) }
      return converted.frameLength > 0 ? AnalyzerInput(buffer: converted) : nil
    }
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
      _ = try await analyzer.analyzeSequence(inputs)
      try Task.checkCancellation()
      try await analyzer.finalizeAndFinishThroughEndOfInput()
      let result = try await reader.value
      try Task.checkCancellation()
      return result
    } catch {
      reader.cancel()
      await analyzer.cancelAndFinishNow()
      throw error
    }
  }
}

final class Capture {
  static let maximumSeconds = 300
  static let format = AVAudioFormat(
    standardFormatWithSampleRate: Double(DictationAudio.rate), channels: 1)!
  let engine = AVAudioEngine()
  // Bound the startup backlog if speech assets are unavailable or slow to load.
  let pipe = AsyncThrowingStream<AVAudioPCMBuffer, Error>.makeStream(
    bufferingPolicy: .bufferingOldest(256))
  private let preview: Bool
  private var converter: Resampler?
  private var tapped = false
  private var stopped = false
  private var samples = [Float]()
  private var failed = false
  private let lock = NSLock()

  init(preview: Bool = true) {
    self.preview = preview
    if !preview { pipe.continuation.finish() }
    // Reserve virtual capacity once. Growing the array on the tap thread can
    // copy many MB midway through a long recording. Leave room for a final tap.
    samples.reserveCapacity(DictationAudio.rate * (Self.maximumSeconds + 1))
  }

  @MainActor func start(level: @escaping @Sendable (Double) -> Void) throws {
    let node = engine.inputNode
    let source = node.inputFormat(forBus: 0)
    guard source.sampleRate > 0, source.channelCount > 0 else { throw VoiceError.device }
    do {
      try installTap(on: node, level: level)
      tapped = true
      try engine.start()
    } catch {
      stop()
      throw VoiceError.device
    }
  }

  // Construct the callback outside MainActor. AVAudioEngine calls it on its tap thread.
  private func installTap(
    on node: AVAudioNode, level: @escaping @Sendable (Double) -> Void
  ) throws {
    #if compiler(>=6.4)
      if #available(macOS 27, *) {
        // The throwing API handles a device disappearing during installation.
        try node.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] input, _ in
          guard let self else { return }
          level((try? append(AVAudioPCMBuffer(copying: input))) ?? -1)
        }
        return
      }
    #endif
    node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] input, _ in
      guard let self else { return }
      level((try? append(input)) ?? -1)
    }
  }

  @discardableResult
  func append(_ input: AVAudioPCMBuffer) throws -> Double {
    try lock.withLock {
      guard !stopped, !failed, input.frameLength > 0 else { return 0 }
      do {
        // The format reported before engine.start() can differ from the first
        // delivered buffer. Bind once to the actual stream, then keep its state.
        if converter == nil { converter = try Resampler(input.format, Self.format) }
        guard let converter else { throw VoiceError.audio }
        let buffer = try converter.convert(input)
        guard buffer.frameLength > 0 else { return 0 }
        guard let channel = buffer.floatChannelData?[0] else { throw VoiceError.audio }
        var rms: Float = 0
        vDSP_rmsqv(channel, 1, &rms, vDSP_Length(buffer.frameLength))
        guard rms.isFinite else { throw VoiceError.audio }
        samples.append(
          contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        if preview, case .dropped = pipe.continuation.yield(buffer) {
          // Never accept an incomplete preview as a final transcription.
          pipe.continuation.finish(throwing: VoiceError.audio)
        }
        return min(1, sqrt(Double(rms) * 5))
      } catch {
        failed = true
        throw error
      }
    }
  }

  @MainActor func stop() {
    if tapped {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      tapped = false
    }
    lock.withLock { stopped = true }
    pipe.continuation.finish()
  }

  func audio() throws -> [Float] {
    let recording = try lock.withLock {
      if failed { throw VoiceError.audio }
      return samples
    }
    return DictationAudio.utterance(recording)
  }
}
