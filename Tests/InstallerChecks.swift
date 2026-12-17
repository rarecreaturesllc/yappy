import Foundation

@main
struct InstallerChecks {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("Test 🐶 " + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let installer = Installer(archive: URL(fileURLWithPath: CommandLine.arguments[1]),
                              library: root.appendingPathComponent("Library"))
    let app = try installer.install()
    precondition(app.path == root.path + "/Library/Input Methods/yappy.app")
    let before = try app.resourceValues(forKeys: [.fileResourceIdentifierKey])
    let again = try installer.install()
    let after = try again.resourceValues(forKeys: [.fileResourceIdentifierKey])
    precondition(before.fileResourceIdentifier!.isEqual(after.fileResourceIdentifier))

    let uninstaller = Uninstaller(library: installer.library)
    let sibling = app.deletingLastPathComponent().appendingPathComponent("Other.app")
    let history = installer.library.appendingPathComponent(
      "Containers/\(Installer.identifier)/Data/Library/Application Support/yap/transcripts.json")
    let sentinel = Data("keep".utf8)
    try fm.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
    try sentinel.write(to: history)
    try sentinel.write(to: sibling)
    enum PreparationFailure: Error { case busy }
    do {
      try uninstaller.remove(prepare: { _, _ in throw PreparationFailure.busy },
                             trash: { _ in fatalError("Removed a busy app") })
      fatalError("Ignored preparation failure")
    } catch PreparationFailure.busy {}
    precondition(fm.fileExists(atPath: app.path))

    let trashed = root.appendingPathComponent("Trash/yappy.app")
    try fm.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
    var prepared = false
    try uninstaller.remove(prepare: { url, build in
      precondition(!prepared && url.path == app.path && build > 0)
      prepared = true
    }, trash: { url in
      precondition(prepared && url.path == app.path)
      try fm.moveItem(at: url, to: trashed)
    })
    precondition(!fm.fileExists(atPath: app.path) && fm.fileExists(atPath: trashed.path))

    func expectRefusal() throws {
      do {
        try uninstaller.remove(prepare: { _, _ in fatalError("Prepared an unsafe target") },
                               trash: { _ in fatalError("Trashed an unsafe target") })
        fatalError("Accepted an unsafe target")
      } catch is InstallError {}
    }
    try expectRefusal()
    try fm.createDirectory(at: app, withIntermediateDirectories: false)
    let marker = app.appendingPathComponent("keep")
    try Data().write(to: marker)
    do { _ = try installer.install(); fatalError("Replaced unrelated directory") } catch is InstallError {}
    try expectRefusal()
    precondition(fm.fileExists(atPath: marker.path))
    try fm.removeItem(at: app)
    try fm.createSymbolicLink(at: app, withDestinationURL: trashed)
    do { _ = try installer.install(); fatalError("Followed symlink") } catch is InstallError {}
    try expectRefusal()
    precondition(fm.fileExists(atPath: trashed.path))
    for url in [sibling, history] {
      let data = try Data(contentsOf: url)
      precondition(data == sentinel)
    }
    print("Installation, reinstall, uninstall, busy app, data preservation and unsafe target checks passed")
  }
}
