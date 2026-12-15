import AppKit
import Carbon.HIToolbox
import InputBridge
import InputMethodKit

@objc(YapController) final class YapController: IMKInputController {
  static weak var active: YapController?
  private var recipient: Any?
  func insert(_ text: String, into identifier: String, whileCurrent: () -> Bool = { true })
    -> YapDelivery
  {
    guard Self.active === self else { return .unavailable }
    return YapInsert(client() ?? recipient, identifier, text) {
      Self.active === self && whileCurrent()
    }
  }
  override func activateServer(_ sender: Any!) {
    super.activateServer(sender)
    recipient = sender
    // Don't call back across the process boundary during activation. Some
    // clients are waiting for this very callback before accepting requests.
    Self.active = self
  }
  override func deactivateServer(_ sender: Any!) {
    recipient = nil
    if Self.active === self { Self.active = nil }
    super.deactivateServer(sender)
  }
  override func inputControllerWillClose() {
    recipient = nil
    if Self.active === self { Self.active = nil }
    super.inputControllerWillClose()
  }
  // Never consume normal keyboard input, including while switching sources.
  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool { false }
  override func recognizedEvents(_ sender: Any!) -> Int { 0 }
}

@MainActor final class Insertion {
  static let shared = Insertion()
  private var server: IMKServer?
  private var previous: TISInputSource?
  private var target: NSRunningApplication?
  private var ticket = 0
  private var activationObserver: NSObjectProtocol?
  private var lastRecipient: NSRunningApplication?
  private weak var lastController: YapController?
  private var reconnecting = false
  private var interrupted = false
  static var identifier: String {
    Bundle.main.bundleIdentifier ?? "com.rarecreaturesllc.inputmethod.yap"
  }

  func start() {
    if server == nil { server = YapStartServer() }
    guard activationObserver == nil else { return }
    activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] notification in
      guard
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
          as? NSRunningApplication
      else { return }
      MainActor.assumeIsolated { self?.activated(app) }
    }
  }

  private func activated(_ app: NSRunningApplication) {
    if app != lastRecipient { invalidateConnection() }
    guard let target, app != target else { return }
    if reconnecting && app == .current { return }
    interrupted = true
  }

  func invalidateConnection() {
    lastRecipient = nil
    lastController = nil
  }

  static func source(all: Bool = false) -> TISInputSource? {
    let properties = [kTISPropertyBundleID as String: identifier] as CFDictionary
    let list = TISCreateInputSourceList(properties, all)?.takeRetainedValue() as? [TISInputSource]
    return list?.first
  }

  static var selected: Bool {
    guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
      let value = TISGetInputSourceProperty(current, kTISPropertyBundleID)
    else { return false }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String == identifier
  }

  var ready: Bool { server != nil && Self.source() != nil }
  func enable() -> String {
    let app = Bundle.main.bundleURL
    guard app.deletingLastPathComponent().lastPathComponent == "Input Methods" else {
      return "Move yappy.app to ~/Library/Input Methods and reopen it first."
    }
    if Self.source(all: true) == nil { TISRegisterInputSource(app as CFURL) }
    if let input = Self.source(all: true) { TISEnableInputSource(input) }
    if server == nil { start() }
    return ready
      ? ""
      : "In Keyboard settings, add yappy under Text Input → Edit. You may need to log out and back in first."
  }

  func captureTarget() {
    reset()
    interrupted = false
    target = NSWorkspace.shared.frontmostApplication
    if target != lastRecipient { invalidateConnection() }
  }

  func reset() {
    ticket += 1
    if let previous, Self.selected { TISSelectInputSource(previous) }
    previous = nil
    target = nil
    reconnecting = false
  }

  enum Outcome: Equatable { case inserted, unavailable, uncertain }
  func deliver(_ text: String) async throws -> Outcome {
    let token = ticket
    defer { if ticket == token { reset() } }
    try Task.checkCancellation()
    guard !text.isEmpty, let target, let id = target.bundleIdentifier, id != Self.identifier,
      valid(target), server != nil, let source = Self.source()
    else { return .unavailable }

    // IMK can keep a session alive when a keyboard layout is restored. Only
    // reuse a previously successful controller for the same uninterrupted app.
    let warm =
      lastRecipient == target && lastController != nil && lastController === YapController.active
    let alreadySelected = Self.selected
    if !warm && !alreadySelected { YapController.active = nil }
    invalidateConnection()
    if !alreadySelected {
      guard let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        TISSelectInputSource(source) == noErr
      else { return .unavailable }
      previous = original
    }
    for attempt in 0...2 {
      try Task.checkCancellation()
      guard token == ticket, valid(target) else { break }
      if attempt > 0 {
        guard Self.selected, let previous else { break }
        try await reconnect(
          source, previousSource: previous, app: target, token: token, refresh: attempt == 2)
      }
      // Give the client's activation/deactivation messages a turn on the
      // main run loop before inspecting a possibly retained connection.
      try await Task.sleep(for: .milliseconds(warm && attempt == 0 ? 4 : 8))
      let timeout = [12, 145, 380][attempt]
      let limit = ContinuousClock.now + .milliseconds(timeout)
      repeat {
        try Task.checkCancellation()
        guard token == ticket, !interrupted else { return .unavailable }
        if attempt > 0 && NSApp.isActive {
          try await Task.sleep(for: .milliseconds(6))
          continue
        }
        guard valid(target) else { return .unavailable }
        if let controller = YapController.active {
          guard Self.selected else { return .unavailable }
          let result = controller.insert(text, into: id) {
            token == self.ticket && self.valid(target) && Self.selected && !Task.isCancelled
          }
          switch result {
          case .sent:
            if valid(target), YapController.active === controller {
              lastController = controller
              lastRecipient = target
            }
            return .inserted
          case .uncertain: return .uncertain
          case .blocked: return .unavailable
          default:
            // Disconnected or a different client. Wait for a fresh callback.
            if YapController.active === controller { YapController.active = nil }
          }
        }
        try await Task.sleep(for: .milliseconds(6))
      } while ContinuousClock.now < limit
    }
    try Task.checkCancellation()
    guard ticket == token else { throw CancellationError() }
    return .unavailable
  }

  // An editor may wait for keyboard focus to return before connecting.
  // First hand focus back without another source change. Only cycle the
  // layout if the editor still hasn't connected after the first attempt.
  private func reconnect(
    _ source: TISInputSource, previousSource: TISInputSource, app: NSRunningApplication,
    token: Int, refresh: Bool
  ) async throws {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.alphaValue = 0.01
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    let field = NSTextField(string: "")
    panel.contentView = field
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    configuration.addsToRecentItems = false
    reconnecting = true
    defer {
      if NSApp.isActive && !app.isTerminated && !interrupted {
        NSApp.yieldActivation(to: app)
        app.activate(options: [])
      }
      panel.orderOut(nil)
      if token == ticket { reconnecting = false }
    }
    _ = try? await NSWorkspace.shared.openApplication(
      at: Bundle.main.bundleURL, configuration: configuration)
    try Task.checkCancellation()
    guard token == ticket, !interrupted, !IsSecureEventInputEnabled(), Self.selected,
      valid(app) || NSWorkspace.shared.frontmostApplication == NSRunningApplication.current
    else { return }
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
    try await Task.sleep(for: .milliseconds(refresh ? 24 : 9))
    guard refresh, token == ticket, panel.isKeyWindow, !interrupted, !IsSecureEventInputEnabled(),
      Self.selected, TISSelectInputSource(previousSource) == noErr
    else { return }
    try await Task.sleep(for: .milliseconds(24))
    guard token == ticket, panel.isKeyWindow, !interrupted, !IsSecureEventInputEnabled(),
      let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
      CFEqual(current, previousSource)
    else { return }
    if TISSelectInputSource(source) == noErr { previous = previousSource }
    try await Task.sleep(for: .milliseconds(30))
  }

  private func valid(_ app: NSRunningApplication) -> Bool {
    !interrupted && !app.isTerminated && NSWorkspace.shared.frontmostApplication == app
      && !IsSecureEventInputEnabled()
  }
}
