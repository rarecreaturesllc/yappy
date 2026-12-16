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
    try fm.removeItem(at: app)
    try fm.createDirectory(at: app, withIntermediateDirectories: false)
    let marker = app.appendingPathComponent("keep")
    try Data().write(to: marker)
    do { _ = try installer.install(); fatalError("Replaced unrelated directory") } catch is InstallError {}
    precondition(fm.fileExists(atPath: marker.path))
    try fm.removeItem(at: app)
    try fm.createSymbolicLink(at: app, withDestinationURL: root)
    do { _ = try installer.install(); fatalError("Followed symlink") } catch is InstallError {}
    print("Installation, reinstall, unexpected directory and symlink checks passed")
  }
}
