import AVFoundation
import FluidAudio
import Speech
import SwiftUI

enum Phase { case ready, loading, preparing, listening, finishing, copied, error }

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

  private func releaseWhenIdle() {
    idle?.cancel()
    idle = Task {
      try? await Task.sleep(for: .seconds(90))
      if !Task.isCancelled { await model.unload() }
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
    if let active = current {
      active.stop()
      Task { await active.analyzer.cancelAndFinishNow() }
    }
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
    cancel()
    idle?.cancel()
    let token = generation
    levels = Array(repeating: 0, count: 28)
    phase = .preparing
    operation = Task {
      do {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.microphone }
        try Task.checkCancellation()
        let capture = try await Capture()
        try Task.checkCancellation()
        current = capture
        Task { try? await model.prepare(download: false) }
        reader = Task {
          var transcript = Transcript()
          do {
            for try await result in capture.module.results {
              try Task.checkCancellation()
              transcript.update(String(result.text.characters), final: result.isFinal)
              if token == generation { preview = transcript.text }
            }
            return transcript.text
          } catch {
            if token == generation { fail(error) }
            throw error
          }
        }
        try await capture.start(refine: true) { [weak self = self] value in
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
        deadline = Task {
          try? await Task.sleep(for: .seconds(300))
          if !Task.isCancelled && token == generation { finish() }
        }
      } catch { if token == generation { fail(error) } }
    }
  }

  static func clean(_ text: String, removeFillers: Bool) -> String {
    guard removeFillers else { return text }
    return text.replacingOccurrences(
      of: #"(?i)(?<![\w’-])(?:um+|uh+|erm+)\b[, ]*"#, with: "", options: .regularExpression
    )
    .trimmingCharacters(in: .whitespacesAndNewlines)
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
        try await capture.analyzer.finalizeAndFinishThroughEndOfInput()
        var text = try await reader.value
        let audio = try capture.audio()
        if !audio.isEmpty && !text.isEmpty {
          do {
            try await model.prepare(download: false)
            let refined = try await model.decode(audio)
            try Task.checkCancellation()
            if !refined.isEmpty { text = refined } else { notice = "Apple Speech fallback" }
          } catch {
            if generation == token {
              notice = "Apple Speech fallback"
              prepared = false
            }
          }
        }
        guard token == generation else { return }
        text = Self.clean(text, removeFillers: UserDefaults.standard.bool(forKey: "clean"))
        guard !text.isEmpty else { throw NoSpeech() }
        history?.add(text)
        if UserDefaults.standard.bool(forKey: "space") { text += " " }
        deadline?.cancel()
        current = nil
        self.reader = nil
        let outcome = try await Insertion.shared.deliver(text)
        guard token == generation else { return }
        let fallback = notice.isEmpty ? "" : " · Apple Speech"
        switch outcome {
        case .inserted: notice = "Sent to cursor" + fallback
        case .pasted: notice = "Paste requested · ⌘V if needed"
        case .copied: notice = "Copied · ⌘V to paste" + fallback
        case .uncertain: notice = "Check your text · delivery uncertain"
        }
        preview = ""
        phase = .copied
        try await Task.sleep(for: .seconds(2))
        if token == generation {
          cancel()
        }
      } catch { if token == generation { fail(error) } }
    }
  }
}

struct NoSpeech: LocalizedError {
  var errorDescription: String? { "No speech detected. Try speaking closer to your microphone." }
}
struct CopyError: LocalizedError {
  var errorDescription: String? { "Couldn’t copy to the clipboard. Try again." }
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
    case .ready, .copied, .error:
      holding = hold
      return .start
    default: return .none
    }
  }
}
