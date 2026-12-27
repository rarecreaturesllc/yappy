import AppKit
import Carbon.HIToolbox
import InputBridge

// Keep the Carbon shortcut until the original editor can handle Return.
// Accessibility remains available if the physical key must be consumed.
// Changing focus, clicking into the transcript or losing the source disarms it.
@MainActor final class ReturnKey {
  static let shared = ReturnKey()
  nonisolated static let setting = "submitOnReturn"
  private weak var session: Session?
  private weak var controller: YapController?
  private var target: NSRunningApplication?
  private var previous: TISInputSource?
  private var revision = 0
  private var connection: Task<Void, Never>?
  private var handling = false
  private var markedDraft = ""
  private static let composer = "com.openai.codex"
  private var authorization: YapController.Publication?
  var changed: () -> Void = {}

  // WebKit can dispatch a DOM Enter with keyCode 229 even when IMK consumes
  // the key. Keep browsers insert-only unless explicitly supported.
  // IMK identifies the application, not the origin of the focused page.
  private static let chrome = "com.google.Chrome"

  // Launch Services only looks up local HTTPS handlers. No URL is opened.
  private static let browsers = Set(
    NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.invalid")!)
      .compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })

  static func supports(_ id: String) -> Bool {
    supports(id, browsers: browsers)
  }

  static func supports(_ id: String, browsers: Set<String>) -> Bool {
    if id == chrome { return true }
    return !id.isEmpty && id != Insertion.identifier && !YapIsSafari(id)
      && !id.hasPrefix("com.apple.Safari.WebApp") && !browsers.contains(id.lowercased())
  }

  static func isPlainReturn(_ key: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
    (key == kVK_Return || key == kVK_ANSI_KeypadEnter)
      && flags.intersection([.shift, .control, .option, .command]).isEmpty
  }

  // A key nonactivating panel can make NSApp.isActive true even while the
  // destination is frontmost. Require full deactivation in start(), after
  // the recorder has yielded the keyboard, not during this preflight.
  static var canPrepare: Bool {
    guard UserDefaults.standard.bool(forKey: setting), !IsSecureEventInputEnabled(),
      !NSApp.isActive || NSApp.keyWindow is RecorderPanel,
      let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    else { return false }
    return supports(id)
  }

  // ChatGPT can rebuild its composer after insertion. Give its input client
  // first chance to process the physical key while it still owns the draft.
  static func prefersPhysicalReturn(in id: String, hasAccessibility: Bool) -> Bool {
    id == composer || (id == chrome && !hasAccessibility)
  }

  // Select the input method before microphone startup and before the
  // nonactivating panel can pull focus away from the original composer.
  func prepareComposer(_ session: Session) {
    guard session.phase == .preparing, Self.canPrepare,
      let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
      Self.prefersPhysicalReturn(in: id, hasAccessibility: session.accessibleTarget != nil),
      Insertion.shared.recordingTargetIsCurrent, Insertion.shared.ready else { return }
    session.returnPending = true
    start(session)
  }

  func start(_ session: Session) {
    func recording() -> Bool { session.phase == .listening || session.phase == .preparing }
    let before = revision
    guard self.session == nil, UserDefaults.standard.bool(forKey: Self.setting),
      recording(), Insertion.shared.recordingTargetIsCurrent,
      Insertion.shared.ready,
      !IsSecureEventInputEnabled(), !NSApp.isActive,
      let app = NSWorkspace.shared.frontmostApplication,
      let id = app.bundleIdentifier, Self.supports(id), before == revision, recording()
    else {
      if before == revision { session.returnPending = false }
      return
    }
    revision &+= 1
    let token = revision
    self.session = session
    target = app
    // Callbacks may stop and restart listening with the same Session and app.
    func eligible() -> Bool {
      !app.isTerminated && NSWorkspace.shared.frontmostApplication == app &&
        !NSApp.isActive && !IsSecureEventInputEnabled() && UserDefaults.standard.bool(forKey: Self.setting) &&
        recording() && !Task.isCancelled &&
        revision == token
    }
    func abort() { stop(ifCurrent: token) }
    let selected = Insertion.selected
    guard eligible() else { abort(); return }
    if !selected {
      guard let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        let source = Insertion.source(),
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        CFEqual(current, original), !CFEqual(current, source), eligible()
      else { abort(); return }
      // stop() can run inside selection or even after a failed switch.
      previous = original
      guard TISSelectInputSource(source) == noErr, eligible() else { abort(); return }
    }
    connection = Task { [weak self] in
      // Never call the remote client during its activation callback.
      var recovering = false
      let directProbes = [0, 20]
      let delays = directProbes + [10, 15, 25, 50, 100, 200, 360]
      for (index, delay) in delays.enumerated() {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard !Task.isCancelled, let self, self.revision == token else { return }
        if recovering && NSApp.isActive { continue }
        guard self.valid(app), Insertion.shared.recordingTargetIsCurrent else {
          self.stop(ifCurrent: token)
          return
        }
        if let candidate = YapController.active, let observed = candidate.publication,
          candidate.acceptsReturn(in: id), self.valid(app), !Task.isCancelled, candidate.owns(observed)
        {
          guard self.revision == token, self.awaitingClient else { return }
          self.arm(session, candidate, observed)
          return
        }
        // Give a slow first activation a single focus handoff without writing
        // anything. Only a later verified probe can arm submission.
        if index == directProbes.count - 1, self.revision == token, !Task.isCancelled, self.valid(app) {
          recovering = true
          try? await Insertion.shared.connectForReturn(to: app)
        }
      }
      self?.stop(ifCurrent: token)
    }
  }

  private func arm(_ session: Session, _ candidate: YapController, _ observed: YapController.Publication) {
    controller = candidate
    authorization = observed
    session.returnPending = false
    session.returnArmed = true
    changed()
    if session.hasEdits { previewTyping(session, candidate) }
  }

  func stop(ifCurrent expected: Int? = nil) {
    guard expected == nil || expected == revision, session != nil, !handling else { return }
    revision &+= 1
    let token = revision
    connection?.cancel()
    connection = nil
    let old = markedDraft
    markedDraft = ""
    if !old.isEmpty, let app = target, let id = app.bundleIdentifier, let candidate = controller {
      _ = YapStageDraft(candidate.client(), id, old, "", false) {
        self.revision == token && self.ownsInput(app) && self.accepts(candidate)
      }
    }
    guard revision == token else { return }
    let wasArmed = authorization != nil
    authorization = nil
    controller = nil
    session?.returnPending = false
    session?.returnArmed = false
    session = nil
    target = nil
    if wasArmed { changed() }
    guard revision == token, let original = previous else { return }
    let source = Insertion.selected ? Insertion.source() : nil
    let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    guard revision == token else { return }
    previous = nil
    if let source, let current, CFEqual(current, source) { TISSelectInputSource(original) }
  }

  // Cross the revision wrap with a reused recorder, without selecting a keyboard.
  static func checkDeferredStop(_ recorder: Session) {
    let key = ReturnKey()
    key.revision = Int.max - 8
    var expired = [Int]()
    for _ in 0..<20 {
      key.session = recorder
      for token in expired { key.stop(ifCurrent: token) }
      precondition(key.session === recorder)
      expired.append(key.revision)
      key.stop(ifCurrent: key.revision)
      precondition(key.session == nil)
    }
  }

  func switched(to app: NSRunningApplication) {
    if let target, target != app { stop() }
  }

  func disconnected(_ old: YapController) {
    guard controller === old else { return }
    let token = revision
    // Reclaim the shortcut synchronously. Restore the keyboard only after
    // Text Input Services has finished deactivating the connection.
    authorization = nil
    session?.returnArmed = false
    changed()
    DispatchQueue.main.async { [weak self, old] in
      if self?.controller === old, self?.authorization == nil { self?.stop(ifCurrent: token) }
    }
  }

  // IMK can ask for the event mask during activation, before the first
  // verified client probe. Individual events still require ownership.
  var awaitingClient: Bool {
    (session?.phase == .listening || session?.phase == .preparing) && session?.returnPending == true && target != nil
  }

  func accepts(_ candidate: YapController) -> Bool {
    guard let authorization else { return false }
    return controller === candidate && candidate.owns(authorization)
  }

  private func ownsInput(_ app: NSRunningApplication) -> Bool {
    target == app && !app.isTerminated && NSWorkspace.shared.frontmostApplication == app
      && !NSApp.isActive && !IsSecureEventInputEnabled() && Insertion.selected
  }

  private func valid(_ app: NSRunningApplication) -> Bool {
    ownsInput(app) && UserDefaults.standard.bool(forKey: Self.setting)
  }

  static func printable(_ text: String?, flags: NSEvent.ModifierFlags) -> String? {
    guard flags.intersection([.control, .command, .function]).isEmpty,
      let text, !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil
    else { return nil }
    return text
  }

  static func edit(_ session: Session, key: UInt16, characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
    guard session.phase == .listening || session.phase == .preparing else { return false }
    let draft = session.preview
    if key == kVK_Delete && flags.intersection([.control, .command, .option, .function]).isEmpty {
      session.editPreview(String(draft.dropLast()))
    } else if let text = printable(characters, flags: flags) {
      session.editPreview(draft + text)
    } else {
      return false
    }
    return true
  }

  // Appending and backspacing stay in the draft while the physical Return
  // remains available to the verified editor. A click opts into local editing.
  func type(_ event: NSEvent, from candidate: YapController) -> Bool {
    guard !handling, let session, let app = target, valid(app),
      Insertion.shared.recordingTargetIsCurrent else { return false }
    // A keystroke can activate the input client before the next connection
    // probe. Perform the same checks here so the next key can be Return.
    if !accepts(candidate) {
      let token = revision
      guard awaitingClient, let id = app.bundleIdentifier, let observed = candidate.publication,
        candidate.acceptsReturn(in: id), valid(app), Insertion.shared.recordingTargetIsCurrent,
        revision == token, candidate.owns(observed), awaitingClient || accepts(candidate)
      else { return false }
      if awaitingClient {
        connection?.cancel()
        arm(session, candidate, observed)
      }
    }
    // Some clients deliver Escape directly to the active composition.
    if event.keyCode == kVK_Escape, accepts(candidate),
      event.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty
    {
      session.cancel()
      return true
    }
    guard Self.edit(session, key: event.keyCode, characters: event.characters,
      flags: event.modifierFlags) else { return false }
    previewTyping(session, candidate)
    return true
  }

  // Chromium dispatches a composing Enter before the final insert. Keep a
  // real IME composition in the empty field so that Enter cannot pick a hint.
  private func previewTyping(_ session: Session, _ candidate: YapController) {
    guard let app = target, app.bundleIdentifier == Self.composer, accepts(candidate),
      session.preview != markedDraft else { return }
    let next = session.preview
    let token = revision
    if YapStageDraft(candidate.client(), Self.composer, markedDraft, next, false, {
      self.valid(app) && self.accepts(candidate) && self.revision == token &&
        (session.phase == .listening || session.phase == .preparing)
    }) { markedDraft = next }
  }

  // true consumes Return. false lets the editor perform its native Return
  // action, synchronously after the verified insertion, exactly once.
  func handle(_ candidate: YapController, sender: Any?) -> Bool {
    guard accepts(candidate), !handling, let session, session.phase == .listening, session.returnArmed,
      let app = target, let id = app.bundleIdentifier
    else { return true }
    let token = revision
    handling = true
    defer {
      handling = false
      DispatchQueue.main.async { self.stop(ifCurrent: token) }
    }
    let maySubmit = session.finishWithReturn { text in
      guard self.valid(app), self.accepts(candidate) else { return .focusChanged }
      if !self.markedDraft.isEmpty {
        let old = self.markedDraft
        self.markedDraft = ""
        let ok = YapStageDraft(sender, id, old, text, true) {
          self.valid(app) && self.accepts(candidate) && session.phase == .finishing
        }
        return ok ? .inserted : .uncertain
      }
      // If the preview was rejected, do not let an empty composer interpret
      // this Return as acceptance of a suggested prompt.
      if id == Self.composer, session.hasEdits, !YapHasExistingDraft(sender, id) {
        return .unavailable
      }
      let receipt = YapReceipt()
      let current = {
        self.valid(app) && self.accepts(candidate) && session.phase == .finishing
      }
      let result = YapInsertNoting(sender, id, text, receipt, current)
      // A web editor can echo the insertion one read late. Never repeat
      // the write or let Return through without the same client's receipt.
      if result == .uncertain, id == Self.composer, current(),
        YapConfirm(sender, id, receipt), current() { return .inserted }
      // A physical Return cannot wait for another activation.
      return Insertion.deliveryOutcome(result, blocked: .focusChanged, unknown: .unavailable) ?? .unavailable
    }
    return !maySubmit
  }
}
