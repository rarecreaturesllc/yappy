import AppKit
import Carbon.HIToolbox
import OSLog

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

  // Web editors swap in nonbreaking spaces, zero-width markers and line
  // breaks of their own. Compare the words, not that formatting.
  static func plain(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    var gap = false
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\u{200B}", "\u{200C}", "\u{2060}", "\u{FEFF}": continue
      case _ where scalar.properties.isWhitespace: gap = true; continue
      default: break
      }
      if gap && !result.isEmpty { result.append(" ") }
      gap = false
      switch scalar {
      case "\u{2018}", "\u{2019}": result.append("'")
      case "\u{201C}", "\u{201D}": result.append("\"")
      default: result.append(scalar)
      }
    }
    return String(result)
  }

  // Replacing a selection with the same words still counts as an insertion.
  var unselected: String { (value as NSString).replacingCharacters(in: selection, with: "\n") }

  // The draft gained this text since the previous snapshot. A phrase that
  // was already there never counts as evidence of a new insertion.
  static func gained(_ text: String, before: String?, after: String) -> Bool {
    let wanted = plain(text)
    guard !wanted.isEmpty else { return false }
    func count(_ value: String) -> Int { plain(value).components(separatedBy: wanted).count - 1 }
    // Two new copies would mean the text was written twice.
    return before.map { count(after) == count($0) + 1 } ?? (count(after) > 0)
  }

  // Match the input method's rules for one separating space at a caret.
  func spaced(_ text: String) -> String {
    guard selection.length == 0, let first = text.first, let last = text.last else { return text }
    let units = value as NSString
    func character(_ index: Int) -> Character? {
      guard index >= 0, index < units.length else { return nil }
      return units.substring(with: units.rangeOfComposedCharacterSequence(at: index)).first
    }
    let left = character(selection.location - 1)
    let right = character(selection.location)
    let open = "([{‘“'/-@#$", close = ".,!?;:%…)]}’”'/-"
    if let left, !left.isWhitespace {
      return first.isWhitespace || open.contains(left) || close.contains(first) ? text : " " + text
    }
    guard let right, !right.isWhitespace, !close.contains(right), !last.isWhitespace,
      !open.contains(last) else { return text }
    return text + " "
  }
}

final class Field {
  let pid: pid_t
  private let application: AXUIElement
  private var editor: AXUIElement?
  private var baseline: FieldSnapshot?
  private var woke = false
  // Whether the last look found a text field. The remembered one may be stale.
  private var recognized = false
  private var lostFocus = false
  private static let manual = "AXManualAccessibility"
  // Longer documents are recognized but not copied. The input method
  // verifies its own edit there without reading the whole value.
  private static let limit = 200_000

  init?(pid: pid_t) {
    guard pid > 0, Self.active(pid) else { return nil }
    self.pid = pid
    application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 0.2)
    if let element = focused(), Self.isText(element) { editor = element }
  }

  // Only undo what this recording turned on in the other app.
  deinit {
    if woke { AXUIElementSetAttributeValue(application, Self.manual as CFString, kCFBooleanFalse) }
  }

  // An XPC service never hears that another app came forward, so NSWorkspace's
  // frontmost app and a stored NSRunningApplication stay as they were first
  // read. Only a newly made instance reports who is in front now.
  private static func active(_ pid: pid_t) -> Bool {
    AXIsProcessTrusted() && NSRunningApplication(processIdentifier: pid)?.isActive == true
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
    return result
  }

  // Safari can proxy the focused editor to a separate web content process.
  // Resolve it through the original browser.
  private func focused() -> AXUIElement? {
    guard let value = Self.attribute(application, kAXFocusedUIElementAttribute),
      CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    let element = value as! AXUIElement
    AXUIElementSetMessagingTimeout(element, 0.2)
    return element
  }

  private static func isSecure(_ element: AXUIElement) -> Bool {
    attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
  }

  // A custom editor can use a generic role. Accept it when it reports a
  // caret and says that its selected text can be replaced.
  private static func isText(_ element: AXUIElement) -> Bool {
    guard !isSecure(element), attribute(element, kAXEnabledAttribute) as? Bool != false else { return false }
    if let role = attribute(element, kAXRoleAttribute) as? String,
      [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return true }
    return attribute(element, kAXSelectedTextRangeAttribute) != nil && canReplaceSelection(element)
  }

  private static func canReplaceSelection(_ element: AXUIElement) -> Bool {
    var writable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &writable) == .success
      && writable.boolValue
  }

  private static let controls: Set<String> = [
    kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
    kAXMenuItemRole, kAXSliderRole, kAXImageRole, kAXTableRole, kAXOutlineRole, kAXRowRole,
    kAXCellRole, kAXListRole, kAXBrowserRole, "AXLink",
  ]

  private func focus(on element: AXUIElement?) -> FieldFocus {
    guard Self.active(pid) else { return .denied }
    if IsSecureEventInputEnabled() { return .secure }
    guard let element else { return .unknown }
    if Self.isSecure(element) { return .secure }
    if Self.isText(element) { return .text }
    let role = Self.attribute(element, kAXRoleAttribute) as? String
    return role.map(Self.controls.contains) == true ? .other : .unknown
  }

  private static func snapshot(_ editor: AXUIElement) -> FieldSnapshot? {
    if let count = attribute(editor, kAXNumberOfCharactersAttribute) as? Int, count > limit { return nil }
    guard let raw = attribute(editor, kAXSelectedTextRangeAttribute),
      CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var range = CFRange()
    guard AXValueGetValue(raw as! AXValue, .cfRange, &range),
      let value = attribute(editor, kAXValueAttribute) as? String else { return nil }
    return FieldSnapshot(value, NSRange(location: range.location, length: range.length))
  }

  // Follow the caret at the moment of delivery. If focus slipped onto a
  // control, return it to the field the recording began in. An undescribed
  // focus may be a real editor, so never move away from one.
  func prepare(wake: Bool) -> FieldFocus {
    baseline = nil
    // The recorder may still be handing the keyboard back.
    for _ in 0..<15 where !Self.active(pid) { usleep(10_000) }
    var element = focused()
    var state = focus(on: element)
    if state == .other, let editor, Self.isText(editor),
      AXUIElementSetAttributeValue(editor, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
    {
      usleep(20_000)
      element = focused()
      state = focus(on: element)
    }
    // Electron describes its fields only after an assistive app asks. Ask
    // only when the input method couldn't connect, then turn it off again.
    if wake, state == .unknown, !woke,
      Self.attribute(application, Self.manual) as? Bool != true,
      AXUIElementSetAttributeValue(application, Self.manual as CFString, kCFBooleanTrue) == .success
    {
      woke = true
      let deadline = ContinuousClock.now + .milliseconds(700)
      while state == .unknown, ContinuousClock.now < deadline {
        usleep(25_000)
        element = focused()
        state = focus(on: element)
      }
    }
    lostFocus = false
    recognized = state == .text
    if state == .text, let element {
      editor = element
      baseline = Self.snapshot(element)
    }
    return state
  }

  func spaced(_ text: String) -> String { baseline?.spaced(text) ?? text }

  private func isCurrent() -> Bool {
    guard let editor, let now = focused() else { return false }
    return now == editor && focus(on: now) == .text
  }

  private static func expired(_ limit: Double) -> Bool { ProcessInfo.processInfo.systemUptime >= limit }

  // Replace only the selection, never the whole value. Once the app accepts
  // the edit, an unchanged field may only be late. Never write again.
  func insert(_ text: String, before limit: Double) -> FieldWrite {
    guard !text.isEmpty, let editor, baseline != nil, Self.canReplaceSelection(editor), isCurrent(),
      !Self.expired(limit) else { return .unsupported }
    switch AXUIElementSetAttributeValue(editor, kAXSelectedTextAttribute as CFString, text as CFString) {
    case .success: return landed(text) == .confirmed ? .confirmed : .ambiguous
    case .attributeUnsupported, .notImplemented, .illegalArgument, .actionUnsupported: return .unsupported
    default: return .ambiguous
    }
  }

  // Editors in another process can publish a change several frames late.
  func landed(_ text: String) -> FieldWrite {
    guard let editor else { return .unsupported }
    // A long typed transcript is still arriving while the field grows.
    let cap = ContinuousClock.now + .seconds(6)
    var deadline = ContinuousClock.now + .milliseconds(400)
    var previous: String?
    var readable = false
    repeat {
      // Some editors rebuild the field while they apply an edit. Accept a
      // different one only when the original is gone.
      let element = Self.isText(editor) ? editor : focused().flatMap { Self.isText($0) ? $0 : nil } ?? editor
      if let after = Self.snapshot(element) {
        readable = true
        if let baseline, FieldSnapshot.gained(text, before: baseline.unselected, after: after.value) {
          self.editor = element
          return .confirmed
        }
        if let previous, previous != after.value {
          deadline = min(cap, ContinuousClock.now + .milliseconds(400))
        }
        previous = after.value
      }
      usleep(8_000)
    } while ContinuousClock.now < deadline && Self.active(pid)
    return readable && baseline != nil ? .ambiguous : .unsupported
  }

  // One event carries at most 20 UTF-16 units. Never split a character.
  static func chunks(_ text: String) -> [[UniChar]] {
    var result = [[UniChar]]()
    for character in text {
      let units = Array(character.utf16)
      if let last = result.last, last.count + units.count <= 20 {
        result[result.count - 1] += units
      } else if units.count <= 20 {
        result.append(units)
      } else {
        for scalar in character.unicodeScalars {
          let part = Array(String(scalar).utf16)
          if let last = result.last, last.count + part.count <= 20 { result[result.count - 1] += part }
          else { result.append(part) }
        }
      }
    }
    return result
  }

  // Build every event before posting the first, so a transcript is either
  // typed in full or not at all.
  static func events(typing text: String) -> [CGEvent]? {
    // Foundation counts the joiners inside emoji as control characters.
    guard !text.isEmpty, text.rangeOfCharacter(from: .newlines) == nil,
      !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
      let source = CGEventSource(stateID: .privateState) else { return nil }
    var events = [CGEvent]()
    for units in chunks(text) {
      for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return nil }
        event.flags = []
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        events.append(event)
      }
    }
    return events
  }

  static func returnEvents() -> [CGEvent]? {
    guard let source = CGEventSource(stateID: .privateState) else { return nil }
    let events = [true, false].compactMap {
      CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: $0)
    }
    events.forEach { $0.flags = [] }
    return events.count == 2 ? events : nil
  }

  // Requires a recognized text field. Letters sent anywhere else could
  // trigger an app's single-key shortcuts.
  func type(_ text: String, before limit: Double) -> Bool {
    guard let events = Self.events(typing: text), isCurrent(), !Self.expired(limit) else { return false }
    events.forEach { $0.postToPid(pid) }
    return true
  }

  // Keep failure reasons local. Never log a draft, field value or window title.
  private static let log = Logger(subsystem: "com.rarecreaturesllc.inputmethod.yap", category: "Return")

  // The app receives its events in order, so Return follows the text. Skip
  // it if focus has moved to a control or to a different field.
  func send(before limit: Double) -> ReturnAttempt {
    let element = focused()
    switch focus(on: element) {
    case .denied, .other, .secure:
      Self.log.notice("Return blocked by inactive app, control or secure input")
      return .blocked
    case .unknown:
      // A composer may briefly disappear from AX when the input source
      // switches back. Never treat that gap as permission to send.
      if recognized {
        if !lostFocus { Self.log.notice("Return waiting for editor focus") }
        lostFocus = true
        return .settling
      }
    case .text:
      // After a gap only the original editor can resume the pending send.
      if recognized, let editor, let element, element != editor, lostFocus || Self.isText(editor) {
        Self.log.notice("Return blocked by changed editor")
        return .blocked
      }
    }
    guard let events = Self.returnEvents(), Self.active(pid), !IsSecureEventInputEnabled(),
      !Self.expired(limit) else {
      Self.log.notice("Return failed final event, deadline or foreground check")
      return .blocked
    }
    events.forEach { $0.postToPid(pid) }
    return .posted
  }
}
