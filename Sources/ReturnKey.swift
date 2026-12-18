import AppKit
import Carbon.HIToolbox
import InputBridge

// The field's own physical key is the only event that can submit a draft.
// Keep Carbon's insert-only shortcut until the same editor is connected.
// Changing focus, editing the transcript or losing the source disarms it.
@MainActor final class ReturnKey {
  static let shared = ReturnKey()
  nonisolated static let setting = "submitOnReturn"
  private weak var session: Session?
  private weak var controller: YapController?
  private var target: NSRunningApplication?
  private var previous: TISInputSource?
  private var connection: Task<Void, Never>?
  private var handling = false
  private var authorization: YapController.Publication?
  var changed: () -> Void = {}

  // WebKit can dispatch a DOM Enter with keyCode 229 even when IMK consumes
  // the key. Keep the exclusive insert-only shortcut for web browsers.
  // Launch Services only looks up local HTTPS handlers. No URL is opened.
  private static let browsers = Set(
    NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.invalid")!)
      .compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })

  static func supports(_ id: String) -> Bool {
    !id.isEmpty && id != Insertion.identifier && !YapIsSafari(id)
      && !id.hasPrefix("com.apple.Safari.WebApp") && !browsers.contains(id.lowercased())
  }

  static func isPlainReturn(_ key: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
    (key == kVK_Return || key == kVK_ANSI_KeypadEnter)
      && flags.intersection([.shift, .control, .option, .command]).isEmpty
  }

  // Decide which controls to draw on the first frame. Only a verified
  // connection below can actually release the insert-only Return shortcut.
  static var canPrepare: Bool {
    guard UserDefaults.standard.bool(forKey: setting), !IsSecureEventInputEnabled(),
      !NSApp.isActive, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    else { return false }
    return supports(id)
  }

  func start(_ session: Session) {
    guard self.session == nil, UserDefaults.standard.bool(forKey: Self.setting),
      session.phase == .listening, Insertion.shared.ready,
      !IsSecureEventInputEnabled(), !NSApp.isActive,
      let app = NSWorkspace.shared.frontmostApplication,
      let id = app.bundleIdentifier, Self.supports(id)
    else {
      session.returnPending = false
      return
    }
    self.session = session
    target = app
    if !Insertion.selected {
      guard let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        let source = Insertion.source(), TISSelectInputSource(source) == noErr
      else {
        stop()
        return
      }
      previous = original
    }
    connection = Task { [weak self] in
      // Never call the remote client during its activation callback.
      for delay in [0, 20, 30, 60, 120, 240, 360] {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard !Task.isCancelled, let self else { return }
        guard self.valid(app) else {
          self.stop()
          return
        }
        if let candidate = YapController.active, let observed = candidate.publication,
          candidate.acceptsReturn(in: id), self.valid(app), !Task.isCancelled, candidate.owns(observed)
        {
          self.controller = candidate
          self.authorization = observed
          session.returnPending = false
          session.returnArmed = true
          self.changed()
          return
        }
      }
      self?.stop()
    }
  }

  func stop() {
    guard session != nil, !handling else { return }
    connection?.cancel()
    connection = nil
    let wasArmed = authorization != nil
    authorization = nil
    controller = nil
    session?.returnPending = false
    session?.returnArmed = false
    session = nil
    target = nil
    if wasArmed { changed() }
    if let original = previous {
      previous = nil
      if Insertion.selected { TISSelectInputSource(original) }
    }
  }

  func switched(to app: NSRunningApplication) {
    if let target, target != app { stop() }
  }

  func disconnected(_ old: YapController) {
    guard controller === old else { return }
    // Reclaim the shortcut synchronously. Restore the keyboard only after
    // Text Input Services has finished deactivating the connection.
    authorization = nil
    session?.returnArmed = false
    changed()
    DispatchQueue.main.async { [weak self, old] in
      if self?.controller === old, self?.authorization == nil { self?.stop() }
    }
  }

  func accepts(_ candidate: YapController) -> Bool {
    guard let authorization else { return false }
    return controller === candidate && candidate.owns(authorization)
  }

  private func valid(_ app: NSRunningApplication) -> Bool {
    target == app && !app.isTerminated && NSWorkspace.shared.frontmostApplication == app
      && !NSApp.isActive && !IsSecureEventInputEnabled() && Insertion.selected
      && UserDefaults.standard.bool(forKey: Self.setting)
  }

  // true consumes Return. false lets the editor perform its native Return
  // action, synchronously after the verified insertion, exactly once.
  func handle(_ candidate: YapController, sender: Any?) -> Bool {
    guard accepts(candidate), !handling, let session, session.phase == .listening,
      let app = target, let id = app.bundleIdentifier
    else { return true }
    handling = true
    defer {
      handling = false
      DispatchQueue.main.async { self.stop() }
    }
    let maySubmit = session.finishWithReturn { text in
      guard self.valid(app), self.accepts(candidate) else { return .focusChanged }
      let result = YapInsertForReturn(sender, id, text) {
        self.valid(app) && self.accepts(candidate) && session.phase == .finishing
      }
      switch result {
      case .sent: return .inserted
      case .uncertain: return .uncertain
      case .composing: return .composing
      case .noCaret: return .noCaret
      case .blocked: return .focusChanged
      default: return .unavailable
      }
    }
    return !maySubmit
  }
}
