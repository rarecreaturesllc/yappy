import AppKit

final class Service: NSObject, AccessibilityProtocol {
  private var field: Field?

  func trust(_ prompt: Bool, reply: @escaping (Bool) -> Void) {
    reply(AXIsProcessTrustedWithOptions(
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary))
  }

  func capture(_ pid: Int32, reply: @escaping (Bool) -> Void) {
    field = AXIsProcessTrusted() ? Field(pid: pid) : nil
    reply(field != nil)
  }

  func unchanged(reply: @escaping (Bool) -> Void) {
    reply(AXIsProcessTrusted() && field?.unchanged() == true)
  }

  func insert(_ text: String, reply: @escaping (Bool) -> Void) {
    reply(AXIsProcessTrusted() && field?.insertIfSupported(text: text) == true)
  }

  func send(_ text: String, reply: @escaping (Bool) -> Void) {
    let target = field
    field = nil
    reply(AXIsProcessTrusted() && target?.send(text: text) == true)
  }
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
