import AppKit
import Carbon.HIToolbox

@MainActor final class AccessibleReturn {
  private let connection = NSXPCConnection(serviceName: "com.rarecreaturesllc.inputmethod.yap.Accessibility")
  private init() {
    connection.remoteObjectInterface = NSXPCInterface(with: AccessibilityProtocol.self)
    connection.resume()
  }
  deinit { connection.invalidate() }

  // Resolve focus before the nonactivating recorder borrows the keyboard.
  // Bound waits even when an editor is hung. Never replay a failed action.
  private func call(_ perform: (AccessibilityProtocol, @escaping (Bool) -> Void) -> Void) -> Bool {
    let ready = DispatchSemaphore(value: 0)
    var result = false
    guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in ready.signal() })
      as? AccessibilityProtocol else { return false }
    perform(proxy) { value in result = value; ready.signal() }
    guard ready.wait(timeout: .now() + .milliseconds(600)) == .success else {
      connection.invalidate()
      return false
    }
    return result
  }

  static func checkService() -> Bool {
    return AccessibleReturn().call { service, done in
      service.trust(false) { _ in done(true) }
    }
  }

  static func trusted(prompt: Bool = false) -> Bool {
    guard Bundle.main.bundleIdentifier == "com.rarecreaturesllc.inputmethod.yap" else { return false }
    return AccessibleReturn().call { $0.trust(prompt, reply: $1) }
  }

  static func capture(_ app: NSRunningApplication?) -> AccessibleReturn? {
    guard let app, app != .current, UserDefaults.standard.bool(forKey: ReturnKey.setting),
      Insertion.shared.recordingTargetIsCurrent, !IsSecureEventInputEnabled() else { return nil }
    let target = AccessibleReturn()
    return target.call { $0.capture(app.processIdentifier, reply: $1) } ? target : nil
  }

  func unchanged() -> Bool { call { $0.unchanged(reply: $1) } }
  func insert(_ text: String) -> Bool { call { $0.insert(text, reply: $1) } }
  func send(_ text: String) -> Bool { call { $0.send(text, reply: $1) } }
}
