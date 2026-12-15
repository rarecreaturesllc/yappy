import AVFoundation
import Speech
import SwiftUI

enum Phase { case ready, loading, preparing, listening, finishing, copied, error }

@MainActor final class Session: ObservableObject {
  @Published var phase: Phase = .ready { didSet { changed() } }
  @Published var preview = ""
  @Published var notice = ""
  @Published var levels = Array(repeating: 0.0, count: 28)
  @Published var shortcut = true
  @Published var enhanced = UserDefaults.standard.bool(forKey: "enhanced") {
    didSet { UserDefaults.standard.set(enhanced, forKey: "enhanced") }
  }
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
  private var pressed: TimeInterval?

  func key(down: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    if down {
      guard pressed == nil else { return }
      if phase == .listening {
        finish()
      } else if !busy {
        begin()
        pressed = now
      }
    } else if let start = pressed {
      pressed = nil
      if now - start >= 0.35 {
        if phase == .preparing { cancel() } else if phase == .listening { finish() }
      }
    }
  }

  func toggle() {
    if phase == .listening { finish() } else if !busy { begin() }
  }

  func changeEngine() {
    guard !busy else { return }
    if enhanced {
      enhanced = false
      Task { await model.unload() }
      return
    }
    cancel()
    idle?.cancel()
    phase = .loading
    operation = Task {
      do {
        try await model.prepare(download: true)
        try Task.checkCancellation()
        enhanced = true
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
    pressed = nil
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
        if enhanced { Task { try? await model.prepare(download: false) } }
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
        try await capture.start(refine: self.enhanced) { [weak self = self] value in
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

  private func finish() {
    guard let capture = current, let reader, phase == .listening else { return }
    let token = generation
    phase = .finishing
    deadline?.cancel()
    capture.stop()
    deadline = Task {
      try? await Task.sleep(for: .seconds(60))
      if !Task.isCancelled && generation == token { fail(VoiceError.audio) }
    }
    operation = Task {
      do {
        try await capture.analyzer.finalizeAndFinishThroughEndOfInput()
        var text = try await reader.value
        let audio = try capture.audio()
        if enhanced && !audio.isEmpty && !text.isEmpty {
          do {
            try await model.prepare(download: false)
            let refined = try await model.decode(audio)
            try Task.checkCancellation()
            if !refined.isEmpty { text = refined } else { notice = "Apple Speech fallback" }
          } catch { if generation == token { notice = "Apple Speech fallback" } }
        }
        guard token == generation else { return }
        guard !text.isEmpty else { throw NoSpeech() }
        deadline?.cancel()
        current = nil
        self.reader = nil
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.setString(text, forType: .string) else { throw CopyError() }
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
