import Darwin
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
  // Let a recovery overlay drop its staged copy when an entry expires or
  // is explicitly removed, including entries hidden by the search filter.
  var didPrune: (([Entry]) -> Void)?
  private let file: URL
  private let defaults: UserDefaults
  private var timer: Timer?
  private var oldest: Date?
  private var epoch = UUID()
  // Off and Delete All revoke outstanding dictations, even after re-enabling.
  var recordingPermit: UUID? { retention != .off && readable && current ? epoch : nil }
  // One generation followed by unresolved row IDs. Never store text in defaults.
  nonisolated private static let deletionKey = "historyDeletion"
  private var generation: String?
  private var revoked = Set<UUID>()
  private var current: Bool { defaults.stringArray(forKey: Self.deletionKey)?.first == generation }
  private var readable = true
  // Serialize writes. A late autosave must never recreate a deleted history.
  private static let writer = DispatchQueue(label: "yappy.history", qos: .utility)
  private var revision: UInt64 = 0
  private var pending: DispatchWorkItem?
  private var onDisk = false

  init(
    directory: URL = URL.applicationSupportDirectory.appending(path: "yap"),
    defaults: UserDefaults = .standard
  ) {
    self.defaults = defaults
    file = directory.appending(path: "transcripts.json")
    retention = Retention(rawValue: defaults.object(forKey: "retention") as? Int ?? 1) ?? .day
    if let state = defaults.stringArray(forKey: Self.deletionKey) {
      generation = state.first
      revoked = Set(state.dropFirst().compactMap(UUID.init(uuidString:)))
    }
    if FileManager.default.fileExists(atPath: file.path) {
      onDisk = true
      do { entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) } catch {
        readable = false
        problem = "History couldn’t be read. Delete All to reset it."
      }
    }
    if !revoked.isEmpty { entries.removeAll { revoked.contains($0.id) } }
    oldest = entries.lazy.map(\.date).min()
    expire()
  }

  func set(_ value: Retention) {
    guard current else { return }
    if value != .off {
      expire()
      // Keep Off across restarts until the old file has actually been removed.
      guard retention != .off || !onDisk else { return }
    }
    retention = value
    defaults.set(value.rawValue, forKey: "retention")
    if value == .off { clear() } else { expire() }
  }

  @discardableResult func add(_ text: String, at now: Date = Date()) -> UUID? {
    guard recordingPermit != nil, !text.isEmpty else { return nil }
    expire(now)
    let id = UUID()
    entries.insert(Entry(id: id, date: now, text: text), at: 0)
    oldest = min(oldest ?? now, now)
    schedule()
    // Keep new text in memory until a blocked cleanup can merge the disk rows.
    guard revoked.isEmpty else { return id }
    let snapshot = entries
    revision += 1
    let token = revision
    pending?.cancel()
    onDisk = true
    let job = DispatchWorkItem { [weak self, file, defaults, generation] in
      let success = defaults.stringArray(forKey: Self.deletionKey)?.first == generation
        && Self.persist(snapshot, to: file)
      DispatchQueue.main.async {
        guard let self, self.revision == token else { return }
        self.pending = nil
        self.problem = success ? nil : "Couldn’t save history. New dictations are only in memory."
      }
    }
    pending = job
    Self.writer.async(execute: job)
    return id
  }

  func flush() { Self.writer.sync {} }
  func remove(_ id: UUID) {
    // If Off failed to unlink the old file, never rewrite its remaining rows.
    if retention == .off { clear() }
    else { save(entries.filter { $0.id != id }) }
  }
  func clear() {
    epoch = UUID()
    save([])
  }

  func expire(_ now: Date = Date()) {
    guard current else { return }
    if retention == .off {
      if onDisk || !entries.isEmpty { clear() }
      return
    }
    if let due, due <= now {
      let kept = entries.filter {
        $0.date.addingTimeInterval(Double(retention.rawValue) * 86400) > now
      }
      if kept.count != entries.count {
        save(kept)
        return
      }
    }
    if !revoked.isEmpty && readable { save(entries) }
    else { schedule() }
  }

  private var due: Date? {
    retention.rawValue > 0 ? oldest?.addingTimeInterval(Double(retention.rawValue) * 86400) : nil
  }

  private func schedule() {
    if timer?.isValid == true, timer?.fireDate == due { return }
    timer?.invalidate()
    timer = nil
    guard let due else { return }
    let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
      Task { @MainActor in self?.expire() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  // Expiration, Off and Delete All are barriers. Once they return, no earlier
  // write can race them, and an error is immediately visible to the user.
  private func save(_ kept: [Entry]) {
    guard current else { return }
    revision += 1
    pending?.cancel()
    pending = nil
    var updated = kept
    let success = Self.writer.sync {
      // Retry against the recovered file. Keep rows that arrived independently.
      if !revoked.isEmpty && retention != .off && FileManager.default.fileExists(atPath: file.path) {
        do {
          let disk = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
          let known = Set(entries.map(\.id)).union(revoked)
          updated = disk.filter { !known.contains($0.id) } + kept
        } catch { return false }
      }
      return Self.persist(updated, to: file)
    }
    if success {
      revoked.removeAll()
      onDisk = !updated.isEmpty
      readable = true
    } else {
      let retained = Set(kept.map(\.id))
      revoked.formUnion(entries.lazy.map(\.id).filter { !retained.contains($0) })
    }
    let next = UUID().uuidString
    generation = next
    defaults.set([next] + revoked.map(\.uuidString), forKey: Self.deletionKey)
    problem = success ? nil : "Couldn’t update history on disk. Check available space and try again."
    oldest = updated.lazy.map(\.date).min()
    entries = updated
    didPrune?(updated)
    schedule()
  }

  nonisolated private static func persist(_ updated: [Entry], to file: URL) -> Bool {
    do {
      if updated.isEmpty {
        // Delete only the transcript file. FileManager.removeItem would recursively
        // erase an unexpected directory at this path, including during startup.
        return file.withUnsafeFileSystemRepresentation { path in
          guard let path else { return false }
          return unlink(path) == 0 || errno == ENOENT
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
      return true
    } catch { return false }
  }
}
