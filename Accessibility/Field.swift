import AppKit
import Carbon.HIToolbox

// AX offsets count UTF-16 code units. Compare those units exactly, even when
// Swift would consider different normalizations of the same string equal.
struct FieldSnapshot {
  let value: String
  let selection: NSRange

  init?(_ value: String, _ selection: NSRange) {
    let count = value.utf16.count
    guard selection.location >= 0, selection.location <= count, selection.length >= 0,
      selection.length <= count - selection.location else { return nil }
    self.value = value
    self.selection = selection
  }

  func same(as other: Self) -> Bool {
    selection == other.selection && value.utf16.elementsEqual(other.value.utf16)
  }

  func matches(_ text: String, after: Self, webKit: Bool = false) -> Bool {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      after.selection.length == 0, after.selection.location >= selection.location else { return false }
    let count = after.selection.location - selection.location
    let length = text.utf16.count
    guard count == length || (selection.length == 0 && count == length + 1),
      value.utf16.prefix(selection.location).elementsEqual(after.value.utf16.prefix(selection.location))
    else { return false }
    let suffix = value.utf16.dropFirst(NSMaxRange(selection))
    let remainder = after.value.utf16.dropFirst(after.selection.location)
    // Safari's empty contenteditable placeholder may expose one line break.
    // Allow only that final line break, never changes to neighboring text.
    guard suffix.elementsEqual(remainder) || (webKit && (
      (suffix.isEmpty && remainder.elementsEqual([10])) ||
      (suffix.elementsEqual([10]) && remainder.isEmpty)
    )) else { return false }
    let inserted = after.value.utf16.dropFirst(selection.location).prefix(count)
    if count == length { return inserted.elementsEqual(text.utf16) }
    // InputBridge may add one adjacent space when inserting at a caret.
    return (selection.location > 0 && inserted.first == 32 && inserted.dropFirst().elementsEqual(text.utf16))
      || (selection.location < value.utf16.count && inserted.last == 32
        && inserted.dropLast().elementsEqual(text.utf16))
  }
}

final class Field {
  private let app: NSRunningApplication
  private let application: AXUIElement
  private let editor: AXUIElement
  private let original: FieldSnapshot
  private var authorized = false
  private var consumed = false

  init?(pid: pid_t) {
    guard pid > 0, let app = NSRunningApplication(processIdentifier: pid),
      Self.active(app) else { return nil }
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 0.2)
    guard let editor = Self.focused(application) else { return nil }
    AXUIElementSetMessagingTimeout(editor, 0.2)
    guard let original = Self.snapshot(editor), Self.focused(application) == editor,
      Self.active(app) else { return nil }
    self.app = app
    self.application = application
    self.editor = editor
    self.original = original
  }

  private static func active(_ app: NSRunningApplication) -> Bool {
    AXIsProcessTrusted() && !IsSecureEventInputEnabled() && !app.isTerminated
      && NSWorkspace.shared.frontmostApplication == app
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
    return result
  }

  // Safari can proxy the focused editor to a separate web content process.
  // Resolve it through the original browser and retain the exact AX identity.
  private static func focused(_ application: AXUIElement) -> AXUIElement? {
    guard let value = attribute(application, kAXFocusedUIElementAttribute),
      CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
  }

  private static func snapshot(_ editor: AXUIElement) -> FieldSnapshot? {
    guard let role = attribute(editor, kAXRoleAttribute) as? String,
      [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else { return nil }
    var subrole: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(editor, kAXSubroleAttribute as CFString, &subrole)
    guard status == .success || status == .attributeUnsupported || status == .noValue,
      subrole as? String != kAXSecureTextFieldSubrole,
      attribute(editor, kAXEnabledAttribute) as? Bool != false,
      let raw = attribute(editor, kAXSelectedTextRangeAttribute),
      CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var range = CFRange()
    guard AXValueGetValue(raw as! AXValue, .cfRange, &range),
      let value = attribute(editor, kAXValueAttribute) as? String else { return nil }
    return FieldSnapshot(value, NSRange(location: range.location, length: range.length))
  }

  private func current() -> FieldSnapshot? {
    guard Self.active(app), Self.focused(application) == editor,
      let snapshot = Self.snapshot(editor), Self.focused(application) == editor,
      Self.active(app) else { return nil }
    return snapshot
  }

  func unchanged() -> Bool {
    authorized = !consumed && current().map(original.same) == true
    return authorized
  }

  private var webKit: Bool {
    app.bundleIdentifier == "com.apple.Safari" || app.bundleIdentifier == "com.apple.SafariTechnologyPreview"
  }

  // Never replace the whole value or retry an ambiguous AX write.
  func insertIfSupported(text: String) -> Bool? {
    let deadline = ContinuousClock.now + .milliseconds(400)
    var writable = DarwinBoolean(false)
    guard authorized, !consumed, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      AXUIElementIsAttributeSettable(editor, kAXSelectedTextAttribute as CFString, &writable) == .success,
      writable.boolValue, unchanged(), ContinuousClock.now < deadline else { return nil }
    let result = AXUIElementSetAttributeValue(editor, kAXSelectedTextAttribute as CFString, text as CFString)
    guard result == .success, let after = current(), original.matches(text, after: after, webKit: webKit)
    else {
      consumed = true
      return false
    }
    return true
  }

  func send(text: String) -> Bool {
    guard authorized, !consumed else { return false }
    consumed = true
    let deadline = ContinuousClock.now + .milliseconds(400)
    guard let source = CGEventSource(stateID: .privateState),
      let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: true),
      let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: false),
      let after = current(), original.matches(text, after: after, webKit: webKit),
      Self.focused(application) == editor, Self.active(app), ContinuousClock.now < deadline
    else { return false }
    down.flags = []
    up.flags = []
    down.postToPid(app.processIdentifier)
    up.postToPid(app.processIdentifier)
    return true
  }
}
