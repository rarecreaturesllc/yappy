import AppKit
import OSLog

final class Service: NSObject, AccessibilityProtocol {
  private var field: Field?

  private func target(_ pid: Int32) -> Field? {
    guard AXIsProcessTrusted() else { return nil }
    if let field, field.pid == pid { return field }
    field = Field(pid: pid)
    return field
  }

  func trust(_ prompt: Bool, reply: @escaping (Bool) -> Void) {
    reply(AXIsProcessTrustedWithOptions(
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary))
  }

  func capture(_ pid: Int32, reply: @escaping (Bool) -> Void) {
    field = nil
    reply(target(pid) != nil)
  }

  func prepare(_ pid: Int32, text: String, wake: Bool, reply: @escaping (Int, String) -> Void) {
    guard let field = target(pid) else { return reply(FieldFocus.denied.rawValue, text) }
    let focus = field.prepare(wake: wake)
    reply(focus.rawValue, field.spaced(text))
  }

  func insert(_ pid: Int32, text: String, before limit: Double, reply: @escaping (Int) -> Void) {
    reply((target(pid)?.insert(text, before: limit) ?? .unsupported).rawValue)
  }

  func type(_ pid: Int32, text: String, before limit: Double, reply: @escaping (Bool) -> Void) {
    reply(target(pid)?.type(text, before: limit) == true)
  }

  func landed(_ pid: Int32, text: String, reply: @escaping (Int) -> Void) {
    reply((target(pid)?.landed(text) ?? .unsupported).rawValue)
  }

  func attemptReturn(_ pid: Int32, before limit: Double, reply: @escaping (Int) -> Void) {
    // A restarted service has lost the original field identity.
    guard let field, field.pid == pid else {
      Logger(subsystem: "com.rarecreaturesllc.inputmethod.yap", category: "Return")
        .notice("Return blocked, the helper no longer holds the recorded field")
      return reply(ReturnAttempt.blocked.rawValue)
    }
    reply(field.send(before: limit).rawValue)
  }

  func finish() { field = nil }
}

final class Listener: NSObject, NSXPCListenerDelegate {
  func listener(_ listener: NSXPCListener, shouldAcceptNewConnection client: NSXPCConnection) -> Bool {
    client.setCodeSigningRequirement(
      "anchor apple generic and identifier \"com.rarecreaturesllc.inputmethod.yap\" and certificate leaf[subject.OU] = \"KTV2G3Z883\"")
    client.exportedInterface = NSXPCInterface(with: AccessibilityProtocol.self)
    client.exportedObject = Service()
    client.resume()
    return true
  }
}

let delegate = Listener()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
