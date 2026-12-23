import Foundation

// What the helper can see at the caret. Unknown means the app doesn't
// describe its focus. It never means that a text field was ruled out.
enum FieldFocus: Int { case denied, text, unknown, other, secure }
// Unsupported means nothing was written, or the field can't be read back.
enum FieldWrite: Int { case unsupported, confirmed, ambiguous }

// Only settling guarantees that no event was posted and focus may recover.
enum ReturnAttempt: Int { case blocked, settling, posted }

// One private service for the app. Every call names its process, so a
// service that macOS relaunched can still finish the current recording.
@objc(YappyAccessibilityProtocol) protocol AccessibilityProtocol {
  func trust(_ prompt: Bool, reply: @escaping (Bool) -> Void)
  func capture(_ pid: Int32, reply: @escaping (Bool) -> Void)
  func prepare(_ pid: Int32, text: String, wake: Bool, reply: @escaping (Int, String) -> Void)
  // Actions carry a deadline in system uptime. A call the app stopped
  // waiting for must never act afterwards.
  func insert(_ pid: Int32, text: String, before limit: Double, reply: @escaping (Int) -> Void)
  func type(_ pid: Int32, text: String, before limit: Double, reply: @escaping (Bool) -> Void)
  func landed(_ pid: Int32, text: String, reply: @escaping (Int) -> Void)
  func attemptReturn(_ pid: Int32, before limit: Double, reply: @escaping (Int) -> Void)
  func finish()
}
