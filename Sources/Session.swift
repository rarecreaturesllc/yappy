import AVFoundation
import Carbon.HIToolbox
import FluidAudio
import Speech
import SwiftUI
import Synchronization

enum Phase { case ready, loading, preparing, listening, finishing, retry, error }

// Speech can revise its entire current phrase. The user owns the words
// they've corrected, including an intentional deletion of every word.
struct DictationDraft {
  private(set) var prefix: String?
  private(set) var speech = ""

  var edited: Bool { prefix != nil }
  var text: String { joining(speech) }

  mutating func recognize(_ words: String) { speech = words }

  // Start a fresh segment only when an edit commits recognized words.
  // Typing several characters must not restart recognition for every key.
  mutating func edit(_ value: String, replacing range: NSRange? = nil) -> Bool {
    let before = text
    if value == before { return false }
    // When a word occurs twice, its spelling alone cannot tell us which
    // occurrence was deleted. Use the editor's original UTF-16 range.
    if edited, !speech.isEmpty, value.hasSuffix(speech),
      range.map({ NSMaxRange($0) <= before.utf16.count - speech.utf16.count })
        ?? !before.hasPrefix(value)
    {
      self.prefix = String(value.dropLast(speech.count))
      return false
    }
    let cut = !speech.isEmpty
    prefix = value
    speech = ""
    return cut
  }

  func joining(_ words: String) -> String {
    guard let prefix, let last = prefix.last else { return words }
    guard let first = words.first else { return prefix }
    let spaced =
      !last.isWhitespace && !first.isWhitespace
      && !"([{“‘/-".contains(last) && !".,!?;:%…)]}”’/-".contains(first)
    return prefix + (spaced ? " " : "") + words
  }
}

// Waveform updates should never redraw the dashboard or all of History.
@MainActor final class Meter: ObservableObject {
  @Published var levels = Array(repeating: 0.0, count: 28)
  private var last = ContinuousClock.now
  func reset() {
    levels = Array(repeating: 0.0, count: 28)
    last = .now
  }
  func append(_ value: Double) {
    let now = ContinuousClock.now
    guard now - last >= .milliseconds(32) else { return }
    last = now
    levels = levels.dropFirst() + [value]
  }
}

@MainActor final class Session: ObservableObject {
  @Published var phase: Phase = .ready { didSet { changed() } }
  @Published var preview = ""
  private var draft = DictationDraft()
  private let dictionary: PersonalDictionary
  // Off unless chosen: editing a draft shouldn't offer to save a rule.
  static let suggestions = "suggestCorrections"
  private var correctionBase: (prefix: String, speech: String)?
  @Published private(set) var correction: Correction?
  @Published private(set) var correctionMessage: String?

  func remember(_ candidate: Correction) {
    guard phase == .listening, candidate == correction else { return }
    let error = dictionary.save(originals: [candidate.original], replacement: candidate.replacement)
    correctionMessage = error ?? "Saved to Dictionary"
    correction = nil
    // Another word in this same segment can now be corrected independently.
    if let base = correctionBase, let prefix = draft.prefix, prefix.hasPrefix(base.prefix) {
      correctionBase = (base.prefix, String(prefix.dropFirst(base.prefix.count)))
    }
  }

  private var segment = 0
  var hasEdits: Bool { draft.edited }
  var endEditing: () -> Void = {}
  @Published var notice = ""
  let meter = Meter()
  @Published var startedAt: Date?
  @Published var inputReady = false
  @Published var retryTitle = "Retry"
  @Published var recoveryAction: String?
  @Published var queued = false
  var showInsertion: () -> Void = {}
  var retryShortcut: () -> Void = {}
  var chooseShortcut: (DictationShortcut) -> Void = { _ in }
  var hideDashboard: () -> Void = {}
  private var recover: (() -> Void)?
  func refreshInput() { inputReady = Insertion.shared.ready }
  func resolveError() {
    guard phase == .error else { return }
    let action = recover
    cancel()
    action?()
  }
  private var stagedEntry: UUID?
  // A failed microphone start must not destroy the only copy of an unsaved retry.
  private var finishAfterStartup = false
  private var startupRetry: String?
  private var permit: UUID?
  private var finalized: String?

  func beginHistory() {
    permit = history?.recordingPermit
  }

  func stageFinal(_ text: String) {
    if let permit, permit == history?.recordingPermit { finalized = text }
  }

  func saveFinal() {
    let text = finalized
    let key = permit
    finalized = nil
    permit = nil
    guard let text, let key, key == history?.recordingPermit else { return }
    stagedEntry = history?.add(text)
  }

  // Sleep and quit can interrupt delivery after recognition has finished.
  func stopAndFlush() {
    saveFinal()
    cancel()
    history?.flush()
  }

  func stageSample() {
    guard inputReady, !busy, phase != .retry else { return }
    stageForInsertion("Hello from yappy.")
  }

  private func owns(_ text: String, id: UUID) -> Bool {
    guard let history, history.recordingPermit != nil else { return false }
    return history.entries.contains {
      $0.id == id && $0.text.utf16.elementsEqual(text.utf16)
        && (history.retention == .forever
          || $0.date.addingTimeInterval(Double(history.retention.rawValue) * 86400) > Date())
    }
  }

  func stageForInsertion(_ text: String, entryID: UUID? = nil) {
    func valid() -> Bool { entryID.map { owns(text, id: $0) } ?? true }
    guard !busy, !text.isEmpty, valid() else { return }
    let token = generation
    hideDashboard()
    // Hiding the dashboard can reenter the app and revoke the selected row.
    guard token == generation, !busy, valid() else { return }
    cancel()
    guard generation == token + 1, phase == .ready, valid() else { return }
    stagedEntry = entryID
    preview = text
    retryTitle = "Insert"
    notice = "Click a text field, then insert."
    phase = .retry
  }
  @Published var shortcut = true
  @Published var binding: DictationShortcut = .optionSpace
  @Published var shortcutIssue: String?
  @Published var prepared = AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory())
  @Published var progress = 0
  @Published var keysUnavailable = false
  @Published private(set) var heardAudio = false
  var hasDraftForReturn: Bool {
    !preview.isEmpty || (heardAudio && UserDefaults.standard.bool(forKey: "compact"))
  }
  @Published var returnPending = false
  @Published var returnArmed = false
  @Published var accessibleTarget: AccessibleReturn?
  var canSubmit: Bool {
    returnArmed || (accessibleTarget != nil && UserDefaults.standard.bool(forKey: ReturnKey.setting))
  }
  var returnReleased: () -> Bool = { true }
  private var requestedReturn = false
  var history: History? {
    didSet {
      oldValue?.didPrune = nil
      history?.didPrune = { [weak self] entries in
        if entries.isEmpty { self?.startupRetry = nil }
        guard let self, let staged = self.stagedEntry,
          !entries.contains(where: { $0.id == staged })
        else { return }
        self.stagedEntry = nil
        if self.phase == .retry || self.phase == .finishing { self.cancel() }
      }
    }
  }
  var showSetup: () -> Void = {}
  var showSettings: () -> Void = {}
  var gesture = GestureState()
  var holdMode: Bool { UserDefaults.standard.bool(forKey: "hold") }
  var autoMode: Bool { UserDefaults.standard.bool(forKey: "adaptiveHold") }
  var changed: () -> Void = {}
  var busy: Bool { [.loading, .preparing, .listening, .finishing].contains(phase) }
  private let model = SecondPass()
  private var current: Capture?
  init(capture: Capture? = nil, dictionary: PersonalDictionary? = nil) {
    self.dictionary = dictionary ?? .shared
    current = capture
  }
  private var operation: Task<Void, Never>?
  private var warmup: Task<Void, Error>?
  private var previewWarmup: Task<LivePreview, Error>?
  private var reader: Task<String, Error>?
  private var idle: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var observer: NSObjectProtocol?
  private var generation = 0

  func key(down pressed: Bool, at time: TimeInterval) {
    let mode: GestureState.Mode = autoMode ? .auto : (holdMode ? .hold : .toggle)
    let action = gesture.handle(down: pressed, phase: phase, mode: mode, at: time)
    if queued != gesture.pending { queued = gesture.pending }
    switch action {
    case .start:
      begin()
    case .finish: complete()
    case .none: break
    }
  }

  func completeWithReturn() {
    guard phase == .listening || phase == .preparing else { return }
    requestedReturn = UserDefaults.standard.bool(forKey: ReturnKey.setting)
    complete()
  }

  func complete() {
    if phase == .listening {
      finish()
    } else if phase == .preparing {
      if preview.isEmpty { cancel() } else { finishAfterStartup = true }
    }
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
    // One unused, single-session analyzer at most. This opens no audio
    // device and never downloads assets. Prepare again after a recording.
    if prepared, previewWarmup == nil, !UserDefaults.standard.bool(forKey: "compact"),
      AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    {
      previewWarmup = Task.detached(priority: .utility) { try await LivePreview(mode: .warmup) }
    }
    idle?.cancel()
    idle = Task {
      try? await Task.sleep(for: .seconds(300))
      if !Task.isCancelled {
        warmup = nil
        previewWarmup?.cancel()
        previewWarmup = nil
        await model.unload()
      }
    }
  }

  func cancel(preservingPress: Bool = false) {
    accessibleTarget = nil
    AccessibleReturn.release()
    requestedReturn = false
    startupRetry = nil
    finishAfterStartup = false
    heardAudio = false
    endEditing()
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
    if !preservingPress { gesture.reset() }
    queued = false
    startedAt = nil
    recoveryAction = nil
    recover = nil
    retryTitle = "Retry"
    finalized = nil
    permit = nil
    stagedEntry = nil
    correctionBase = nil
    correction = nil
    correctionMessage = nil
    draft = DictationDraft()
    preview = ""
    notice = ""
    phase = .ready
  }

  private func fail(_ error: Error) {
    cancel()
    if let voice = error as? VoiceError {
      switch voice {
      case .microphone, .device, .silent:
        recoveryAction = "Settings"
        let link =
          voice == .microphone
          ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
          : "x-apple.systempreferences:com.apple.Sound-Settings.extension?input"
        recover = { if let url = URL(string: link) { NSWorkspace.shared.open(url) } }
      case .missing:
        prepared = false
        recoveryAction = "Set up"
        recover = showSetup
      default: break
      }
    } else if !prepared {
      recoveryAction = "Set up"
      recover = showSetup
    }
    notice = error.localizedDescription
    phase = .error
  }

  // Words already on screen outlive a failure. They wait for Retry and are
  // never inserted or sent on their own, since the end may be missing.
  private func failKeepingDraft(_ error: Error, final: String = "") {
    let text = (final.isEmpty ? draft.text : final).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return fail(error) }
    stageFinal(text)
    saveFinal()
    cancel()
    keepForRetry(text, notice: "\(error.localizedDescription) Check these words before inserting.")
  }

  private func keepForRetry(_ text: String, notice message: String) {
    preview = text
    notice = message
    phase = .retry
  }

  private func begin() {
    guard prepared else {
      showSetup()
      return
    }
    guard let token = prepareStart(secure: IsSecureEventInputEnabled()) else { return }
    // The dashboard has hidden. Keep the original app through recording and decode.
    let destination = Insertion.shared.captureTarget()
    guard token == generation, phase == .preparing else { return }
    if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
      accessibleTarget = AccessibleReturn.capture(destination)
      ReturnKey.shared.prepareComposer(self)
    }
    guard token == generation, phase == .preparing else { return }
    operation = Task {
      do {
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
          guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw VoiceError.microphone
          }
        }
        try Task.checkCancellation()
        let liveText = !UserDefaults.standard.bool(forKey: "compact")
        // Load a model that was released while idle as the microphone opens.
        warmModel()
        let capture = Capture(preview: liveText)
        current = capture
        try capture.start { [weak self = self] value in
          DispatchQueue.main.async {
            guard let self, token == self.generation, self.phase == .listening else { return }
            if value < 0 {
              self.failKeepingDraft(VoiceError.audio)
              return
            }
            if !self.heardAudio, value >= 0.18 {
              self.heardAudio = true
            }
            self.meter.append(value)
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
              self?.finish(interrupted: true)
            }
          }
        }
        startupRetry = nil
        startedAt = Date()
        phase = .listening
        if finishAfterStartup {
          finishAfterStartup = false
          finish()
          return
        }
        if liveText {
          startPreview(capture)
        } else {
          previewWarmup?.cancel()
          previewWarmup = nil
        }
        deadline = Task {
          try? await Task.sleep(for: .seconds(Capture.maximumSeconds))
          if !Task.isCancelled && token == generation { finish() }
        }
      } catch { startFailed(error, token: token) }
    }
  }

  func prepareStart(secure: @autoclosure () -> Bool) -> Int? {
    let retry = phase == .retry && retryTitle == "Retry" && stagedEntry == nil && !preview.isEmpty
    let previous = retry ? preview : nil
    if phase != .ready {
      let before = generation
      cancel(preservingPress: true)
      guard generation == before + 1, phase == .ready else { return nil }
    }
    guard !secure() else {
      notice = "Secure input is on. Choose a regular text field."
      if let previous { preview = previous }
      phase = retry ? .retry : .error
      return nil
    }
    idle?.cancel()
    let token = generation
    meter.reset()
    beginHistory()
    startupRetry = previous
    phase = .preparing
    return token
  }

  func startFailed(_ error: Error, token: Int) {
    guard token == generation, phase == .preparing else { return }
    guard let previous = preview.isEmpty ? startupRetry : preview else {
      fail(error)
      return
    }
    cancel()
    guard generation == token + 1, phase == .ready else { return }
    preview = previous
    notice = error.localizedDescription
    phase = .retry
  }

  private func startPreview(_ capture: Capture) {
    let token = generation
    segment += 1
    let part = segment
    let preparedPreview = previewWarmup
    previewWarmup = nil
    reader?.cancel()
    reader = Task.detached(priority: .userInitiated) {
      [weak self, stream = capture.pipe.stream] in
      let live: LivePreview
      if let ready = try? await preparedPreview?.value {
        live = ready
      } else {
        live = try await LivePreview()
      }
      try Task.checkCancellation()
      return try await live.transcribe(stream) { [weak self] text, _ in
        Task { @MainActor in
          guard let self, token == self.generation, part == self.segment,
            self.phase == .listening
          else { return }
          self.receivePreview(text)
        }
      }
    }
  }

  func receivePreview(_ text: String) {
    guard phase == .listening else { return }
    let text = dictionary.apply(text)
    guard text != draft.speech else { return }
    draft.recognize(text)
    preview = draft.text
  }

  func editPreview(_ text: String, replacing range: NSRange? = nil) {
    guard phase == .listening || phase == .preparing, text != preview else { return }
    let speech = draft.speech
    let cut = draft.edit(text, replacing: range)
    if cut {
      correctionBase = (String(preview.dropLast(speech.count)), speech)
    }
    correctionMessage = nil
    correction = nil
    if UserDefaults.standard.bool(forKey: Self.suggestions),
      let base = correctionBase, let prefix = draft.prefix, prefix.hasPrefix(base.prefix) {
      correction = Correction(from: base.speech, to: String(prefix.dropFirst(base.prefix.count)))
    }
    if cut, let current {
      heardAudio = false
      current.continueAfterEdit()
      startPreview(current)
    }
    preview = text
  }

  // InputMethodKit needs a synchronous answer for this particular key.
  // If final recognition is slow, consume the key and finish the same task
  // normally. Never send an interim preview or replay Return later.
  func finishWithReturn(_ insert: @escaping (String) -> Insertion.Outcome) -> Bool {
    guard returnArmed else { return false }
    return finish(submitting: insert)
  }

  @discardableResult
  private func finish(
    submitting submit: ((String) -> Insertion.Outcome)? = nil, interrupted: Bool = false
  ) -> Bool {
    guard let capture = current, phase == .listening else { return false }
    let target = accessibleTarget
    let send = requestedReturn || submit != nil
    requestedReturn = false
    endEditing()
    let reader = self.reader
    let token = generation
    phase = .finishing
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    deadline?.cancel()
    capture.stop()
    Insertion.shared.endRecording()
    if submit == nil && !interrupted { Insertion.shared.prepareForDelivery() }
    if UserDefaults.standard.bool(forKey: "sounds") { Task { NSSound(named: "Pop")?.play() } }
    deadline = Task {
      try? await Task.sleep(for: .seconds(60))
      if !Task.isCancelled && generation == token {
        // Don't hand the next recording a model that may be stuck.
        warmup = nil
        failKeepingDraft(VoiceError.audio)
        await model.unload()
      }
    }
    let audio: [Float]
    do {
      audio = try capture.audio()
      guard !audio.isEmpty || draft.edited else {
        let seconds = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        throw seconds >= 1 ? VoiceError.silent : NoSpeech()
      }
    } catch {
      failKeepingDraft(error)
      return false
    }
    func commitReturn(_ words: String, using submit: (String) -> Insertion.Outcome) -> Bool {
      guard token == generation, phase == .finishing else { return false }
      reader?.cancel()
      let text = finalText(words)
      if text.isEmpty {
        resumeOrDismiss()
        return false
      }
      stageFinal(text)
      let outcome = submit(text)
      guard token == generation, phase == .finishing else { return false }
      deadline?.cancel()
      current = nil
      self.reader = nil
      saveFinal()
      completeInsertion(outcome, text: text)
      return outcome == .inserted
    }
    if let submit, audio.isEmpty { return commitReturn("", using: submit) }
    let ready = submit == nil ? nil : ReturnResult()
    let decode = Task.detached(priority: .userInitiated) { [model, warmup] in
      do {
        var words = ""
        if !audio.isEmpty {
          try await warmup?.value
          try Task.checkCancellation()
          words = try await model.decode(audio)
        }
        ready?.publish(words)
        return words
      } catch {
        ready?.publish(nil)
        throw error
      }
    }
    if let submit, let words = ready?.take(),
      !words.isEmpty || (draft.edited && draft.speech.isEmpty && !heardAudio)
    {
      return commitReturn(words, using: submit)
    }
    operation = Task {
      var text = ""
      do {
        do {
          text = try await withTaskCancellationHandler {
            try await decode.value
          } onCancel: {
            decode.cancel()
          }
        } catch {
          guard token == generation else { return }
          warmup = nil
          await model.unload()
        }
        guard token == generation else { return }
        if text.isEmpty && !audio.isEmpty {
          if let reader {
            // A late preview or dropped buffer must never become a partial result.
            text = (try? await reader.value) ?? ""
          }
          try Task.checkCancellation()
          if text.isEmpty {
            do {
              text = try await LivePreview(mode: .replay).transcribe(audio)
            } catch {
              if !draft.edited { throw error }
            }
          }
        } else {
          reader?.cancel()
        }
        guard token == generation else { return }
        text = finalText(text)
        if text.isEmpty && draft.edited {
          resumeOrDismiss()
          return
        }
        guard !text.isEmpty else { throw NoSpeech() }
        deadline?.cancel()
        current = nil
        self.reader = nil
        stageFinal(text)
        if !UserDefaults.standard.bool(forKey: "compact") { preview = text }
        if interrupted {
          saveFinal()
          let words = text
          cancel()
          keepForRetry(words, notice: "Your microphone changed. Check these words, then insert.")
          return
        }
        // Permission can finish loading during recording. Recover the helper
        // before insertion, while the original destination is still known.
        var field = target
        if send, field == nil, Insertion.shared.recordingTargetIsCurrent {
          if !AccessibleReturn.isTrusted { await AccessibleReturn.refreshTrust() }
          guard token == generation, phase == .finishing, !Task.isCancelled else { return }
          if AccessibleReturn.isTrusted {
            field = AccessibleReturn.capture(NSWorkspace.shared.frontmostApplication)
          }
        }
        try await insert(text, token: token, target: field, send: send)
      } catch { if token == generation { failKeepingDraft(error, final: text) } }
    }
    return false
  }

  func finalText(_ words: String) -> String {
    // Apply only to fresh recognition. The prefix includes literal user edits
    // and the preview fallback has already passed through the dictionary.
    let words = dictionary.apply(words)
    guard draft.edited else { return words }
    return draft.joining(words.isEmpty ? draft.speech : words)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func copyHistory(_ entry: Entry, prepare: () -> Void, write: (String) -> Bool) -> Bool {
    guard owns(entry.text, id: entry.id) else { return false }
    prepare()
    guard owns(entry.text, id: entry.id) else { return false }
    return write(entry.text)
  }

  func copyTranscript(to board: NSPasteboard = .general) {
    copyTranscript(prepare: { board.prepareForNewContents(with: .currentHostOnly) },
                   write: { board.setString($0, forType: .string) })
  }

  func copyTranscript(prepare: () -> Void, write: (String) -> Bool) {
    guard phase == .retry, !preview.isEmpty else { return }
    let token = generation
    let text = preview
    func current() -> Bool {
      token == generation && phase == .retry && preview.utf16.elementsEqual(text.utf16)
    }
    prepare()
    guard current() else { return }
    let copied = write(text)
    guard current() else { return }
    guard copied else {
      notice = "Couldn’t copy. Drag the text instead."
      return
    }
    cancel()
  }

  func retryInsertion(in displayed: Insertion.ManualTarget?) {
    guard phase == .retry, !preview.isEmpty else { return }
    let token = generation
    let text = preview
    let destination = Insertion.shared.captureTarget()
    let captured = Insertion.ManualTarget.snapshot(destination)
    guard Insertion.ManualTarget.matches(displayed, captured) else {
      Insertion.shared.reset()
      return
    }
    let field = AccessibleReturn.capture(destination)
    phase = .finishing
    notice = ""
    operation = Task {
      do {
        try await insert(text, token: token, manualRetry: retryTitle == "Retry", target: field)
      } catch { if token == generation { failKeepingDraft(error, final: text) } }
    }
  }

  private func insert(
    _ text: String, token: Int, manualRetry: Bool = false, target: FieldAgent? = nil, send: Bool = false
  ) async throws {
    let result = try await Delivery.run(
      text, send: send, field: target, typable: { Insertion.typable }, released: returnReleased,
      current: { token == self.generation && self.phase == .finishing && !Task.isCancelled }
    ) { assisted in
      try await Insertion.shared.deliver(text, manualRetry: manualRetry, assisted: assisted)
    }
    guard token == generation, phase == .finishing else { return }
    AccessibleReturn.release()
    saveFinal()
    completeInsertion(result.outcome, text: text)
    guard send, result.outcome == .inserted, !result.sent, phase == .ready else { return }
    let after = generation
    let allowed = await AccessibleReturn.refreshTrust()
    guard after == generation, phase == .ready else { return }
    explainUnsent(allowed: allowed)
  }

  // Text that lands without being sent must never look like a sent message.
  private func explainUnsent(allowed: Bool) {
    if !allowed {
      recoveryAction = "Settings"
      recover = showSettings
    }
    notice = allowed
      ? "Your text is in, but Return didn’t reach the field. Press Return to send it."
      : "Your text is in, but not sent. Turn on Accessibility in Settings so Return can send it."
    phase = .error
  }

  func completeInsertion(_ outcome: Insertion.Outcome, text: String) {
    switch outcome {
    case .inserted:
      // The text in the editor is the confirmation. Dismiss in this turn.
      resumeOrDismiss()
    case .unavailable, .uncertain, .secure, .focusChanged, .noCaret, .composing, .noConnection:
      retryTitle = "Retry"
      gesture.reset()
      queued = false
      refreshInput()
      preview = text
      notice = outcome.message
      phase = .retry
      releaseWhenIdle()
    }
  }

  private func resumeOrDismiss() {
    let resume = gesture.resume(at: ProcessInfo.processInfo.systemUptime)
    cancel(preservingPress: resume)
    if resume { begin() }
  }
}

struct NoSpeech: LocalizedError {
  var errorDescription: String? { "No speech detected. Try speaking closer to your microphone." }
}

// Wait only during an opt-in physical Return callback. No nested run loop,
// retry or delayed key event. The normal finish path never waits on a lock.
private final class ReturnResult: Sendable {
  private let text = Mutex<String?>(nil)
  private let available = DispatchSemaphore(value: 0)

  func publish(_ result: String?) {
    text.withLock { $0 = result }
    available.signal()
  }

  func take() -> String? {
    guard available.wait(timeout: .now() + .milliseconds(650)) == .success else { return nil }
    return text.withLock { $0 }
  }
}
