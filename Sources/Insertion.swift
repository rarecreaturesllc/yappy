import AppKit
import Carbon.HIToolbox
import InputBridge
import InputMethodKit

@objc(YapController) final class YapController: IMKInputController {
  static weak var active: YapController?
  private var recipient: Any?
  func insert(_ text: String, into identifier: String) -> YapDelivery {
    guard Self.active === self else { return .unavailable }
    return YapInsert(client() ?? recipient, identifier, text)
  }
  override func activateServer(_ sender: Any!) {
    super.activateServer(sender)
    recipient = sender
    if YapIsOwnClient(client()) { return }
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
  static var identifier: String {
    Bundle.main.bundleIdentifier ?? "com.rarecreaturesllc.inputmethod.yap"
  }

  func start() { server = YapStartServer() }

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
    target = NSWorkspace.shared.frontmostApplication
  }

  func reset() {
    ticket += 1
    if let previous, Self.selected { TISSelectInputSource(previous) }
    previous = nil
    target = nil
  }

  enum Outcome: Equatable { case inserted, unavailable, uncertain }
  func deliver(_ text: String) async throws -> Outcome {
    let token = ticket
    defer { if ticket == token { reset() } }
    if let target, let id = target.bundleIdentifier, id != Self.identifier, valid(target) {
      if server != nil, let source = Self.source() {
        let original =
          Self.selected ? nil : TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        for attempt in 0...3 {
          try Task.checkCancellation()
          guard token == ticket, valid(target) else { break }
          if let original {
            if attempt == 0 {
              // Many editors connect immediately without activating yappy.
              YapController.active = nil
              guard TISSelectInputSource(source) == noErr else { break }
              previous = original
            } else {
              guard Self.selected else { break }
              try await reconnect(source, previousSource: original, app: target, token: token)
            }
          }
          for _ in 0..<(attempt == 0 ? 6 : 40) {
            try Task.checkCancellation()
            guard token == ticket, Self.selected else { break }
            if attempt > 0 && NSApp.isActive {
              try await Task.sleep(for: .milliseconds(8))
              continue
            }
            guard valid(target) else { break }
            if let controller = YapController.active {
              let result = controller.insert(text, into: id)
              if result == .sent { return .inserted }
              if result == .uncertain { return .uncertain }
            }
            try await Task.sleep(for: .milliseconds(8))
          }
        }
      }
    }
    try Task.checkCancellation()
    guard ticket == token else { throw CancellationError() }
    return .unavailable
  }

  // Some clients connect only when keyboard focus returns to their editor.
  private func reconnect(
    _ source: TISInputSource, previousSource: TISInputSource, app: NSRunningApplication, token: Int
  ) async throws {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.alphaValue = 0.01
    let field = NSTextField(string: "")
    panel.contentView = field
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    configuration.addsToRecentItems = false
    _ = try? await NSWorkspace.shared.openApplication(
      at: Bundle.main.bundleURL, configuration: configuration)
    defer {
      if NSApp.isActive && !app.isTerminated {
        NSApp.yieldActivation(to: app)
        app.activate(options: [])
      }
      panel.orderOut(nil)
    }
    try Task.checkCancellation()
    guard token == ticket,
      valid(app) || NSWorkspace.shared.frontmostApplication == NSRunningApplication.current
    else { return }
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
    try await Task.sleep(for: .milliseconds(24))
    guard token == ticket, panel.isKeyWindow, !IsSecureEventInputEnabled() else { return }
    if Self.selected && previous != nil {
      TISSelectInputSource(previousSource)
      try await Task.sleep(for: .milliseconds(24))
    }
    guard token == ticket, panel.isKeyWindow else { return }
    if TISSelectInputSource(source) == noErr { previous = previousSource }
    try await Task.sleep(for: .milliseconds(30))
  }

  private func valid(_ app: NSRunningApplication) -> Bool {
    !app.isTerminated && NSWorkspace.shared.frontmostApplication == app
      && !IsSecureEventInputEnabled()
  }
}
