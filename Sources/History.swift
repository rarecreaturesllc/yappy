import Foundation

struct Entry: Identifiable, Codable, Equatable {
  let id: UUID
  let date: Date
  let text: String
}

enum Retention: Int, CaseIterable {
  case off = -1
  case day = 1
  case two = 2
  case week = 7
  case forever = 0
  var label: String {
    switch self {
    case .off: "Off"
    case .day: "1 day"
    case .two: "2 days"
    case .week: "7 days"
    case .forever: "Forever"
    }
  }
}

@MainActor final class History: ObservableObject {
  @Published private(set) var entries: [Entry] = []
  @Published private(set) var retention: Retention
  @Published private(set) var problem: String?
  private let file: URL
  private let defaults: UserDefaults
  private var timer: Timer?
  private var readable = true

  init(
    directory: URL = URL.applicationSupportDirectory.appending(path: "yap"),
    defaults: UserDefaults = .standard
  ) {
    self.defaults = defaults
    file = directory.appending(path: "transcripts.json")
    retention = Retention(rawValue: defaults.object(forKey: "retention") as? Int ?? 1) ?? .day
    if FileManager.default.fileExists(atPath: file.path) {
      do { entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) } catch {
        readable = false
        problem = "History couldn’t be read. Delete All to reset it."
      }
    }
    expire()
  }

  func set(_ value: Retention) {
    expire()
    retention = value
    defaults.set(value.rawValue, forKey: "retention")
    expire()
  }

  func add(_ text: String, at now: Date = Date()) {
    guard retention != .off && readable else { return }
    expire(now)
    save([Entry(id: UUID(), date: now, text: text)] + entries)
  }

  func remove(_ id: UUID) { save(entries.filter { $0.id != id }) }
  func clear() { save([]) }

  func expire(_ now: Date = Date()) {
    if retention == .off {
      clear()
      return
    }
    if retention.rawValue > 0 {
      let kept = entries.filter {
        $0.date.addingTimeInterval(Double(retention.rawValue) * 86400) > now
      }
      if kept.count != entries.count {
        save(kept)
        return
      }
    }
    schedule()
  }

  private func schedule() {
    timer?.invalidate()
    guard retention.rawValue > 0, let oldest = entries.map(\.date).min() else { return }
    let due = oldest.addingTimeInterval(Double(retention.rawValue) * 86400)
    let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
      Task { @MainActor in self?.expire() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func save(_ updated: [Entry]) {
    do {
      if updated.isEmpty {
        if FileManager.default.fileExists(atPath: file.path) {
          try FileManager.default.removeItem(at: file)
        }
      } else {
        try FileManager.default.createDirectory(
          at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        var location = file
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? location.setResourceValues(flags)
      }
      problem = nil
      readable = true
      entries = updated
      schedule()
    } catch { problem = "Couldn’t update history on disk. Check available space and try again." }
  }
}
