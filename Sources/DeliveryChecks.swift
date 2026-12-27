import Foundation

// Every combination of what the input method reports, what the field helper
// can do, and which key finished the dictation. No app receives anything.
@MainActor enum DeliveryChecks {
  private final class Agent: FieldAgent {
    var focus = FieldFocus.text, write = FieldWrite.unsupported, typed = FieldWrite.confirmed
    var evidence = FieldWrite.confirmed
    var attempts = [ReturnAttempt]()
    private(set) var log = [String]()
    func prepare(_ text: String, wake: Bool) async -> (focus: FieldFocus, text: String) {
      log.append(wake ? "find" : "look")
      return (focus, wake ? " " + text : text)
    }
    func insert(_ text: String) async -> FieldWrite { log.append("insert"); return write }
    func type(_ text: String) async -> FieldWrite { log.append("type\(text)"); return typed }
    func landed(_ text: String) async -> FieldWrite { log.append("check"); return evidence }
    func send() async -> ReturnAttempt {
      let result = attempts.isEmpty ? .posted : attempts.removeFirst()
      log.append(result == .posted ? "return" : "probe")
      return result
    }
  }

  static func run() async throws {
    for assisted in [true, false] {
      precondition(ReturnKey.prefersPhysicalReturn(in: "com.openai.codex", hasAccessibility: assisted))
      precondition(ReturnKey.prefersPhysicalReturn(in: "com.google.Chrome", hasAccessibility: assisted) == !assisted)
      precondition(!ReturnKey.prefersPhysicalReturn(in: "com.apple.Safari", hasAccessibility: assisted))
    }
    let missing = Insertion.Outcome.noConnection(app: "Editor", predatesInstall: false)
    let direct: [Insertion.Outcome] = [
      .inserted, .uncertain, .unavailable, .noCaret, missing, .focusChanged, .secure, .composing,
    ]
    var cases = 0
    for first in direct {
      for focus in [FieldFocus.denied, .text, .unknown, .other, .secure] {
        for write in [FieldWrite.unsupported, .confirmed, .ambiguous] {
          for evidence in [FieldWrite.unsupported, .confirmed, .ambiguous] {
            for bits in 0..<12 {
              let (send, typable) = (bits & 1 > 0, bits & 2 > 0)
              let typed = [FieldWrite.unsupported, .confirmed, .ambiguous][bits / 4]
              let agent = Agent()
              (agent.focus, agent.write, agent.evidence, agent.typed) = (focus, write, evidence, typed)
              var direct = 0
              let result = try await Delivery.run(
                "text", send: send, field: agent, typable: { typable }, current: { true }
              ) { assisted in
                precondition(assisted == (focus == .text && typable))
                direct += 1
                return first
              }
              let log = agent.log
              let edits = log.filter { $0 == "insert" || $0 == "type text" }.count
              // One Return at most, only on request, last, and only after the text is in.
              precondition(log.filter { $0 == "return" }.count == (send && result.outcome == .inserted ? 1 : 0))
              precondition(result.sent == (log.last == "return"))
              // A second route needs proof that nothing was written, and a text field.
              if edits > 0 { precondition(Delivery.wroteNothing(first) && focus == .text) }
              if log.contains("type text") { precondition(typable) }
              if edits > 1 { precondition(typed == .unsupported) }
              if focus == .secure { precondition(direct == 0 && result.outcome == .secure) }
              else { precondition(direct == 1) }
              // Recognized text field, usable route: the words always get in and go out.
              if focus == .text, Delivery.wroteNothing(first),
                typable && typed != .unsupported ? typed == .confirmed && evidence != .ambiguous : write == .confirmed
              {
                precondition(result.outcome == .inserted && result.sent == send)
              }
              if first == .uncertain, focus != .secure {
                precondition(result.outcome == (evidence == .confirmed ? .inserted : .uncertain))
              }
              cases += 1
            }
          }
        }
      }
    }
    // Without Accessibility the input method's own answer stands.
    for first in direct {
      let result = try await Delivery.run("text", send: true, field: nil, typable: { true }, current: { true }) { _ in first }
      precondition(result == Delivery.Result(outcome: first))
    }
    // A held finishing key delays Return but can't cancel it.
    let held = Agent()
    var waits = 0
    let late = try await Delivery.run(
      "text", send: true, field: held, typable: { true }, released: { false }, current: { true },
      pause: { _ in waits += 1 }) { _ in .inserted }
    precondition(late.sent && waits == 45)
    // A missing focus can recover. A failed or lost reply is final.
    for attempts: [ReturnAttempt] in [[.settling, .settling, .posted], [.blocked],
                                      [.settling, .blocked], Array(repeating: .settling, count: 9)] {
      let agent = Agent()
      agent.attempts = attempts
      var writes = 0
      let result = try await Delivery.run(
        "text", send: true, field: agent, typable: { true }, current: { true },
        pause: { _ in }) { _ in writes += 1; return .inserted }
      precondition(writes == 1 && agent.attempts.isEmpty)
      precondition(result.sent == (attempts.last == .posted))
      precondition(agent.log.filter { $0 == "return" }.count == (result.sent ? 1 : 0))
    }
    let cancelled = Agent()
    cancelled.attempts = [.settling, .posted]
    var recording = true
    let interrupted = try await Delivery.run(
      "text", send: true, field: cancelled, typable: { true }, current: { recording },
      pause: { _ in recording = false }) { _ in .inserted }
    precondition(!interrupted.sent && cancelled.attempts == [.posted])
    // Escape after insertion never sends.
    let escaped = Agent()
    var active = true
    let stopped = try? await Delivery.run(
      "text", send: true, field: escaped, typable: { true }, current: { active }) { _ in active = false; return .inserted }
    precondition(stopped == nil && !escaped.log.contains("return"))
    print("\(cases) delivery and Return combinations passed")
  }
}
