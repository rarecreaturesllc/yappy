import Foundation

struct InstallError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

struct Installer {
  static let identifier = "com.rarecreaturesllc.inputmethod.yap"
  let archive: URL
  let library: URL

  private static func run(_ path: String, _ arguments: [String]) throws {
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: path)
    tool.arguments = arguments
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else {
      throw InstallError("Couldn’t verify or unpack yappy. Download a fresh disk image and try again.")
    }
  }

  static func verifiedBuild(_ app: URL) throws -> Int {
    let requirement = "anchor apple generic and certificate leaf[subject.OU] = KTV2G3Z883 and identifier \"\(Self.identifier)\""
    try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + requirement, app.path])
    let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
    guard let version = info?["CFBundleVersion"] as? String, let build = Int(version) else {
      throw InstallError("Couldn’t read the yappy build number.")
    }
    return build
  }

  func install() throws -> URL {
    let fm = FileManager.default
    let folder = library.appendingPathComponent("Input Methods", isDirectory: true)
    let target = folder.appendingPathComponent("yappy.app", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                           appropriateFor: folder, create: true)
    defer { try? fm.removeItem(at: stage) }
    try Self.run("/usr/bin/ditto", ["-xk", archive.path, stage.path])
    let source = stage.appendingPathComponent("yappy.app")
    let build = try Self.verifiedBuild(source)
    if fm.fileExists(atPath: target.path) {
      guard try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
        throw InstallError("The existing yappy.app is a symbolic link. Move it aside and try again.")
      }
      let existing: Int
      do { existing = try Self.verifiedBuild(target) } catch {
        throw InstallError("There’s an unrecognized item at \(target.path). Move it aside and try again.")
      }
      if existing >= build { return target }
      _ = try fm.replaceItemAt(target, withItemAt: source, options: .usingNewMetadataOnly)
    } else {
      try fm.moveItem(at: source, to: target)
    }
    return target
  }
}
