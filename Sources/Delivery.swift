import Foundation

// The order of routes for one finished transcript. Each later route needs
// proof that the earlier one wrote nothing, and Return needs proof that the
// text arrived. This follows Handy's receipt before auto-submit, without
// borrowing the clipboard to get one.
@MainActor enum Delivery {
  struct Result: Equatable {
    var outcome: Insertion.Outcome
    var sent = false
  }

  static func wroteNothing(_ outcome: Insertion.Outcome) -> Bool {
    switch outcome {
    case .noConnection, .unavailable, .noCaret: true
    case .inserted, .uncertain, .focusChanged, .secure, .composing: false
    }
  }

  static func run(
    _ text: String, send: Bool, field: FieldAgent?, typable: () -> Bool,
    released: () -> Bool = { true }, current: () -> Bool,
    pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    direct: (_ assisted: Bool) async throws -> Insertion.Outcome
  ) async throws -> Result {
    let seen = await field?.prepare(text, wake: false).focus
    if seen == .secure { return Result(outcome: .secure) }
    guard current() else { throw CancellationError() }
    // Shorten the input method's attempts only when a second route is certain.
    var outcome = try await direct(seen == .text && typable())
    guard current() else { throw CancellationError() }
    guard let field else { return Result(outcome: outcome) }

    if wroteNothing(outcome) {
      let (focus, spaced) = await field.prepare(text, wake: true)
      guard current() else { throw CancellationError() }
      if focus == .text {
        // Typing comes first. Keys and the Return behind them stay in order.
        switch typable() ? await field.type(spaced) : .unsupported {
        case .confirmed:
          // Typed in full into a recognized field. If the app can't be read
          // back, it still handles those keys before the Return.
          outcome = await field.landed(spaced) == .ambiguous ? .uncertain : .inserted
        case .ambiguous: outcome = .uncertain
        case .unsupported:
          guard current() else { throw CancellationError() }
          switch await field.insert(spaced) {
          case .confirmed: outcome = .inserted
          case .ambiguous: outcome = .uncertain
          case .unsupported: break
          }
        }
      }
    } else if outcome == .uncertain, await field.landed(text) == .confirmed {
      outcome = .inserted
    }
    guard send, outcome == .inserted else { return Result(outcome: outcome) }
    // Let the finishing key come up first, but never lose the send to it.
    for _ in 0..<45 where !released() { try await pause(.milliseconds(10)) }
    // Retry only an explicit pre-post focus gap. A timeout or lost reply
    // could mean Return already went out. Check cancellation between probes.
    let deadline = ContinuousClock.now + .milliseconds(350)
    for attempt in 0...8 {
      if attempt > 0 {
        try await pause(.milliseconds(40))
        guard ContinuousClock.now < deadline else { break }
      }
      guard current() else { break }
      switch await field.send() {
      case .settling: continue
      case .blocked: return Result(outcome: outcome)
      case .posted: return Result(outcome: outcome, sent: true)
      }
    }
    return Result(outcome: outcome)
  }
}
