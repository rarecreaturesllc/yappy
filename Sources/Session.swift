import AVFoundation
import FluidAudio
import Speech
import SwiftUI

enum Phase { case ready, loading, preparing, listening, finishing, inserted, retry, error }

@MainActor final class Session: ObservableObject {
  @Published var phase: Phase = .ready { didSet { changed() } }
  @Published var preview = ""
  @Published var notice = ""
  @Published var levels = Array(repeating: 0.0, count: 28)
  @Published var shortcut = true
  @Published var prepared = AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory())
  @Published var progress = 0
  @Published var keysUnavailable = false
  var history: History?
  var showSetup: () -> Void = {}
  var gesture = GestureState()
  var holdMode: Bool { UserDefaults.standard.bool(forKey: "hold") }
  var changed: () -> Void = {}
  var busy: Bool { [.loading, .preparing, .listening, .finishing].contains(phase) }
  private let model = SecondPass()
  private var current: Capture?
  private var operation: Task<Void, Never>?
  private var warmup: Task<Void, Error>?
  private var reader: Task<String, Error>?
  private var idle: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var observer: NSObjectProtocol?
  private var generation = 0

  func key(down pressed: Bool) {
    switch gesture.handle(down: pressed, phase: phase, hold: holdMode) {
    case .start:
      begin()
      gesture.holding = holdMode && phase == .preparing
    case .finish: complete()
    case .none: break
    }
  }

  func complete() {
    if phase == .listening { finish() } else if phase == .preparing { cancel() }
  }

  func toggle() {
    if phase == .listening { finish() } else if !busy { begin() }
  }

  func prepareModel() {
    guard !busy else { return }
    cancel()
    idle?.cancel()
    progress = 0
    let token = generation
    phase = .loading
    operation = Task {
      do {
        try await model.prepare(download: true) { [weak self = self] value in
          Task { @MainActor in
            guard let self, self.generation == token else { return }
            self.progress = Int(value.fractionCompleted * 100)
          }
        }
        try Task.checkCancellation()
        prepared = true
        releaseWhenIdle()
        phase = .ready
      } catch { if !Task.isCancelled { fail(error) } }
    }
  }

  func warmModel() {
    guard prepared, warmup == nil else { return }
    warmup = Task { [model] in try await model.prepare(download: false) }
    if !busy { releaseWhenIdle() }
  }

  private func releaseWhenIdle() {
    idle?.cancel()
    idle = Task {
      try? await Task.sleep(for: .seconds(300))
      if !Task.isCancelled {
        warmup = nil
        await model.unload()
      }
    }
  }

  func cancel() {
    Insertion.shared.reset()
    generation += 1
    releaseWhenIdle()
    operation?.cancel()
    reader?.cancel()
    deadline?.cancel()
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    current?.stop()
    current = nil
    reader = nil
    gesture.holding = false
    preview = ""
    notice = ""
    phase = .ready
  }

  private func fail(_ error: Error) {
    cancel()
    notice = error.localizedDescription
    phase = .error
  }

  private func begin() {
    guard prepared else {
      showSetup()
      return
    }
    if phase != .ready { cancel() }
    idle?.cancel()
    let token = generation
    levels = Array(repeating: 0, count: 28)
    phase = .preparing
    operation = Task {
      do {
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
          guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw VoiceError.microphone
          }
        }
        try Task.checkCancellation()
        let capture = Capture()
        current = capture
        try capture.start { [weak self = self] value in
          DispatchQueue.main.async {
            guard let self, token == self.generation else { return }
            if value < 0 {
              self.fail(VoiceError.audio)
              return
            }
            self.levels = self.levels.dropFirst() + [value]
          }
        }
        guard token == generation else {
          capture.stop()
          return
        }
        observer = NotificationCenter.default.addObserver(
          forName: .AVAudioEngineConfigurationChange,
          object: capture.engine, queue: .main
        ) { [weak self = self] _ in
          Task { @MainActor in
            if self?.generation == token && self?.phase == .listening {
              self?.fail(VoiceError.audio)
            }
          }
        }
        phase = .listening
        warmModel()
        reader = Task.detached(priority: .userInitiated) { [weak self = self] in
          let live = try await LivePreview()
          try Task.checkCancellation()
          return try await live.transcribe(capture.pipe.stream) { [weak self] text, _ in
            Task { @MainActor in
              guard let self, token == self.generation, self.phase == .listening else { return }
              self.preview = text
            }
          }
        }
        deadline = Task {
          try? await Task.sleep(for: .seconds(300))
          if !Task.isCancelled && token == generation { finish() }
        }
      } catch { if token == generation { fail(error) } }
    }
  }

  private func finish() {
    guard let capture = current, let reader, phase == .listening else { return }
    let token = generation
    Insertion.shared.captureTarget()
    phase = .finishing
    deadline?.cancel()
    capture.stop()
    if UserDefaults.standard.bool(forKey: "sounds") { NSSound(named: "Pop")?.play() }
    deadline = Task {
      try? await Task.sleep(for: .seconds(60))
      if !Task.isCancelled && generation == token { fail(VoiceError.audio) }
    }
    operation = Task {
      do {
        let audio = try capture.audio()
        guard !audio.isEmpty else { throw NoSpeech() }
        var text = ""
        do {
          try await warmup?.value
          try Task.checkCancellation()
          text = try await model.decode(audio)
        } catch {
          guard token == generation else { return }
          warmup = nil
        }
        guard token == generation else { return }
        if text.isEmpty {
          notice = "Apple Speech fallback"
          text = try await reader.value
        } else {
          reader.cancel()
        }
        guard token == generation else { return }
        guard !text.isEmpty else { throw NoSpeech() }
        history?.add(text)
        deadline?.cancel()
        current = nil
        self.reader = nil
        try await insert(text, token: token)
      } catch { if token == generation { fail(error) } }
    }
  }

  func retryInsertion() {
    guard phase == .retry, !preview.isEmpty else { return }
    let token = generation
    let text = preview
    Insertion.shared.captureTarget()
    phase = .finishing
    notice = ""
    operation = Task {
      do { try await insert(text, token: token) } catch { if token == generation { fail(error) } }
    }
  }

  private func insert(_ text: String, token: Int) async throws {
    let outcome = try await Insertion.shared.deliver(text)
    guard token == generation else { return }
    switch outcome {
    case .inserted:
      notice = notice.isEmpty ? "Sent to cursor" : "Sent to cursor · Apple Speech"
      preview = ""
      phase = .inserted
      try await Task.sleep(for: .milliseconds(180))
      if token == generation { cancel() }
    case .unavailable, .uncertain:
      preview = text
      notice =
        outcome == .uncertain
        ? "Check the field before retrying." : "Click a text field, then retry."
      phase = .retry
      releaseWhenIdle()
    }
  }
}

struct NoSpeech: LocalizedError {
  var errorDescription: String? { "No speech detected. Try speaking closer to your microphone." }
}
struct GestureState {
  enum Action { case start, finish, none }
  var down = false
  var holding = false

  mutating func handle(down pressed: Bool, phase: Phase, hold: Bool) -> Action {
    guard down != pressed else { return .none }
    down = pressed
    if !pressed {
      defer { holding = false }
      return holding && (phase == .listening || phase == .preparing) ? .finish : .none
    }
    switch phase {
    case .listening, .preparing: return .finish
    case .ready, .inserted, .retry, .error:
      holding = hold
      return .start
    default: return .none
    }
  }
}
