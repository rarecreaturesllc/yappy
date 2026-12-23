import AppKit
import Carbon.HIToolbox

@MainActor protocol FieldAgent: AnyObject {
  func prepare(_ text: String, wake: Bool) async -> (focus: FieldFocus, text: String)
  func insert(_ text: String) async -> FieldWrite
  func type(_ text: String) async -> FieldWrite
  func landed(_ text: String) async -> FieldWrite
  func send() async -> ReturnAttempt
}

// The connection stays open so a recording never waits for a process launch.
@MainActor final class AccessibleReturn: FieldAgent {
  private static var connection: NSXPCConnection?
  private(set) static var isTrusted = false
  private let pid: pid_t
  private init(_ pid: pid_t) { self.pid = pid }

  private static func connect() -> NSXPCConnection {
    if let connection { return connection }
    let fresh = NSXPCConnection(serviceName: "com.rarecreaturesllc.inputmethod.yap.Accessibility")
    fresh.remoteObjectInterface = NSXPCInterface(with: AccessibilityProtocol.self)
    fresh.invalidationHandler = { [weak fresh] in
      Task { @MainActor in if connection === fresh { connection = nil } }
    }
    fresh.resume()
    connection = fresh
    return fresh
  }

  // Exactly one of the reply, a connection error or the timeout resumes.
  // Never replay a call, since its action may already have happened.
  private final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }
    func resume(_ value: Value) {
      let waiting = lock.withLock { defer { continuation = nil }; return continuation }
      waiting?.resume(returning: value)
    }
  }

  private static func call<Value: Sendable>(
    _ fallback: Value, within limit: Duration = .milliseconds(1500),
    _ perform: (AccessibilityProtocol, @escaping @Sendable (Value) -> Void) -> Void
  ) async -> Value {
    await withCheckedContinuation { continuation in
      let once = Once(continuation)
      guard let proxy = connect().remoteObjectProxyWithErrorHandler({ _ in once.resume(fallback) })
        as? AccessibilityProtocol else { return once.resume(fallback) }
      perform(proxy) { once.resume($0) }
      Task.detached {
        try? await Task.sleep(for: limit)
        once.resume(fallback)
      }
    }
  }

  // Used by the packaged build's own check, before the app starts running.
  static func checkService() -> Bool {
    let ready = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result = false
    guard let proxy = connect().remoteObjectProxyWithErrorHandler({ _ in ready.signal() })
      as? AccessibilityProtocol else { return false }
    proxy.trust(false) { _ in result = true; ready.signal() }
    return ready.wait(timeout: .now() + .seconds(2)) == .success && result
  }

  @discardableResult
  static func refreshTrust(prompt: Bool = false) async -> Bool {
    guard Bundle.main.bundleIdentifier == "com.rarecreaturesllc.inputmethod.yap" else { return false }
    isTrusted = await call(false) { $0.trust(prompt, reply: $1) }
    return isTrusted
  }

  // Remember the field without delaying the microphone.
  static func capture(_ app: NSRunningApplication?) -> AccessibleReturn? {
    guard isTrusted, let app, app != .current, Insertion.shared.recordingTargetIsCurrent else {
      if !isTrusted { Task { await refreshTrust() } }
      return nil
    }
    let target = AccessibleReturn(app.processIdentifier)
    Task { if !(await call(false) { $0.capture(target.pid, reply: $1) }) { await refreshTrust() } }
    return target
  }

  static func release() {
    guard let connection else { return }
    (connection.remoteObjectProxy as? AccessibilityProtocol)?.finish()
  }

  func prepare(_ text: String, wake: Bool) async -> (focus: FieldFocus, text: String) {
    let reply = await Self.call((FieldFocus.denied.rawValue, text)) { service, done in
      service.prepare(pid, text: text, wake: wake) { done(($0, $1)) }
    }
    return (FieldFocus(rawValue: reply.0) ?? .unknown, reply.1)
  }

  private var limit: Double { ProcessInfo.processInfo.systemUptime + 1.2 }

  // A lost reply may follow a completed write.
  func insert(_ text: String) async -> FieldWrite {
    let value = await Self.call(FieldWrite.ambiguous.rawValue) { $0.insert(pid, text: text, before: limit, reply: $1) }
    return FieldWrite(rawValue: value) ?? .ambiguous
  }
  func type(_ text: String) async -> FieldWrite {
    await Self.call(FieldWrite.ambiguous) { service, done in
      service.type(pid, text: text, before: limit) { done($0 ? .confirmed : .unsupported) }
    }
  }
  func landed(_ text: String) async -> FieldWrite {
    let value = await Self.call(FieldWrite.ambiguous.rawValue, within: .seconds(8)) { $0.landed(pid, text: text, reply: $1) }
    return FieldWrite(rawValue: value) ?? .ambiguous
  }
  func send() async -> ReturnAttempt {
    let value = await Self.call(ReturnAttempt.blocked.rawValue) { $0.attemptReturn(pid, before: limit, reply: $1) }
    return ReturnAttempt(rawValue: value) ?? .blocked
  }
}
