import Foundation

extension App {
  // All times are relative to the timer starting or the handoff returning.
  // No keyboard selection, editor, application activation or actual sleep.
  func testDeliveryTiming() async throws {
    var timers = 0
    for lag in [0, 8] {
      for delivery in [249, 250, 251, 257, 258, 259] {
        for deliveryFirst in [false, true] {
          let wake = 250 + lag
          let expires = delivery > wake || (delivery == wake && !deliveryFirst)
          for stale in [false, true] {
            // A cancellation and a changed request ticket must independently
            // prevent an old timer from restoring a keyboard it no longer owns.
            let timer = Task { @MainActor in
              var restores = 0
              await Insertion.awaitPreparation(token: 42, current: { stale ? 43 : 42 }, pause: { delay in
                precondition(delay == .milliseconds(250))
                if !expires { withUnsafeCurrentTask { $0?.cancel() } }
              }) { restores += 1 }
              return restores
            }
            let restores = await timer.value
            precondition(restores == (expires && !stale ? 1 : 0))
            if !stale {
              var discarded = false
              let canStart = Insertion.claimSelection(
                warm: false, selected: restores == 0, prepared: restores == 0
              ) { discarded = true }
              precondition(canStart && discarded == expires)
            }
            timers += 1
          }
        }
      }
    }
    for warm in [true, false] {
      var discarded = false
      let blocked = Insertion.claimSelection(warm: warm, selected: false, prepared: true) { discarded = true }
      precondition(!blocked && !discarded)
      let allowed = Insertion.claimSelection(warm: warm, selected: false, prepared: false) { discarded = true }
      precondition(allowed && discarded != warm)
    }

    typealias Step = Insertion.ConnectionStep
    let client = Step.plan(for: "test.editor")
    let safari = Step.plan(for: "com.apple.Safari", manualRetry: true)
    let scenarios: [(step: Step, waitMS: Int, warm: Bool)] = [
      (.direct, 12, false), (.direct, 12, true), (.handoff, 130, false),
      (.cycleInPanel, 300, false), (.direct, 80, false), (.handoff, 330, false),
    ]
    let origin = ContinuousClock.now
    var count = 0, missedBefore = 0, recovered = 0
    for (step, budget, warm) in scenarios {
      let plan = budget == 80 || budget == 330 ? safari : client
      let attempt = plan.first { $0.step == step }!
      precondition(attempt.waitMS == budget)
      let start = warm ? 4 : 8
      let limit = start + budget
      let last = start + ((budget - 1) / 6) * 6
      let releases = step == .direct ? [0] : [0, last, last + 1, limit - 1, limit]
      for release in releases {
        for arrival in 0...(limit + 1) {
          // Oracle uses arithmetic on a six-millisecond grid, not the poll loop.
          let ready = max(start, arrival, release)
          let first = start + ((ready - start + 5) / 6) * 6
          let fresh = arrival > last && arrival < limit && release <= last + 6
          let behindPanel = arrival <= last && release > last
          let expected: Int? = first < limit ? first
            : behindPanel && release < limit ? limit - 1 : fresh ? last + 6 : nil
          var elapsed = 0, writes = 0
          let marker = YapController.Publication(at: origin + .milliseconds(arrival))
          let terminal: Insertion.Outcome = arrival.isMultiple(of: 2) ? .inserted : .uncertain
          let result = try await Insertion.pollStep(
            attempt, warm: warm, now: { origin + .milliseconds(elapsed) },
            pause: { delay in
              let ms = elapsed == 0 ? start
                : behindPanel && elapsed == last ? limit - 1 - last
                : behindPanel && elapsed == limit - 1 ? last + 6 - elapsed : 6
              precondition(delay == .milliseconds(ms))
              elapsed += ms
              precondition(elapsed <= last + 6)
            }, publication: { elapsed >= arrival ? marker : nil },
            current: { true }, panelActive: { elapsed < release }
          ) { observed in
            precondition(elapsed >= release)
            guard let observed else { return nil }
            precondition(observed === marker && elapsed >= arrival)
            writes += 1
            return terminal
          }
          precondition(result == (expected == nil ? nil : terminal))
          precondition(writes == (expected == nil ? 0 : 1) && elapsed == (expected ?? last + 6))
          // The old schedule already accepted fresh callbacks during its last sleep.
          if ready < limit && first >= limit && !fresh {
            missedBefore += 1
            if result == terminal && writes == 1 && elapsed < limit { recovered += 1 }
          }
          count += 1
        }
      }
      let interrupted = try await Insertion.pollStep(
        attempt, warm: warm, pause: { _ in }, publication: { nil },
        current: { false }, panelActive: { true }
      ) { _ in preconditionFailure("Interrupted request probed the editor") }
      precondition(interrupted == .focusChanged)
    }
    precondition(missedBefore == 1542 && recovered == missedBefore)
    print("\(timers) preparation races and \(count) activation schedules passed, \(recovered) early panel recoveries")
    // A pending preparation uses the first direct settle, never an extra
    // sleep. Even an immediately available client must wait for confirmation.
    var pending = 0
    for attempt in [client[0], safari[0]] {
      for arrival in 0...9 {
        for revoked in [false, true] {
          var waits = 0, confirmations = 0, probes = 0
          let result = try await Insertion.pollStep(
            attempt, warm: false, pause: { duration in
              waits += 1
              precondition(waits == 1 && duration == .milliseconds(8))
            }, selectionFailure: {
              precondition(waits == 1)
              confirmations += 1
              return arrival > 8 ? .unavailable : nil
            }, publication: { YapController.Publication(at: origin) },
            current: { !revoked }, panelActive: { false }
          ) { _ in
            precondition(confirmations == 1)
            probes += 1
            return .uncertain
          }
          let expected: Insertion.Outcome = revoked ? .focusChanged : arrival == 9 ? .unavailable : .uncertain
          precondition(result == expected && probes == (expected == .uncertain ? 1 : 0))
          precondition(waits == 1 && confirmations == (revoked ? 0 : 1))
          pending += 1
        }
      }
    }
    print("\(pending) pending keyboard selection checks passed")
    try await testPanelWake()
  }

  // Handoff starts polling at 8 ms, reaches its last ordinary tick at 134,
  // and has a 138 ms deadline. Inject late wakes on either side of each bound.
  private func testPanelWake() async throws {
    enum Change: CaseIterable {
      case stable, replaced, heldReplacement, deadline, removed, interrupted, rejected, absent, probed, cancelled
    }
    let origin = ContinuousClock.now
    let attempt = Insertion.ConnectionStep.plan(for: "test.editor")[1]
    var count = 0
    for change in Change.allCases {
      for lag in [0, 999, 1000, 3000, 7000, 7001] {
        let task = Task { @MainActor in
          let old = YapController.Publication(at: origin)
          let fresh = YapController.Publication(at: origin + .milliseconds(change == .deadline ? 138 : 136))
          var elapsed = 0, splits = 0, writes = 0, probes = 0
          do {
            let result = try await Insertion.pollStep(
              attempt, warm: false, now: { origin + .microseconds(elapsed) },
              pause: { delay in
                if delay == .milliseconds(3) && elapsed == 134000 {
                  splits += 1
                  elapsed = 137000 + lag
                  if change == .cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                } else {
                  elapsed += Int(delay.components.attoseconds / 1_000_000_000_000)
                }
                precondition(delay > .zero && elapsed <= max(140000, 137000 + lag))
              }, publication: {
                if change == .absent || (change == .removed && elapsed >= 136000) { return nil }
                if (change == .replaced || change == .heldReplacement) && elapsed >= 136000 { return fresh }
                if change == .deadline && elapsed >= 138000 { return fresh }
                return old
              }, current: { change != .interrupted || elapsed < 135000 },
              panelActive: {
                if change == .probed && elapsed == 8000 { return false }
                return elapsed < (change == .heldReplacement || change == .deadline ? 138000 : 135000)
              }
            ) { marker in
              guard marker != nil else { return nil }
              probes += 1
              if change == .probed { return nil }
              if change == .rejected { return .noCaret }
              writes += 1
              return .uncertain
            }
            let early = lag < 1000
            let fresh = change == .replaced || change == .heldReplacement
            let wrote = early && change == .stable || fresh && lag <= 7000
            let expected: Insertion.Outcome? = wrote ? .uncertain
              : early && change == .interrupted ? .focusChanged
              : early && change == .rejected ? .noCaret : nil
            precondition(result == expected && writes == (wrote ? 1 : 0))
            precondition(probes == (wrote || change == .probed || (early && change == .rejected) ? 1 : 0))
            precondition(change != .cancelled)
          } catch is CancellationError {
            precondition(change == .cancelled && writes == 0 && probes == 0)
          }
          precondition(splits == (change == .probed || change == .absent ? 0 : 1))
        }
        try await task.value
        count += 1
      }
    }
    print("\(count) panel wake jitter, revocation and cancellation checks passed")
  }
}
