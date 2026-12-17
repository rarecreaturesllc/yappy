import Foundation

struct Uninstaller {
  let library: URL

  private func verify(_ target: URL) throws -> Int {
    for url in [target.deletingLastPathComponent(), target] {
      guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
        throw InstallError("Can’t uninstall through a symbolic link. Check your Library’s Input Methods folder.")
      }
    }
    return try Installer.verifiedBuild(target)
  }

  func remove(prepare: (URL, Int) throws -> Void, trash: (URL) throws -> Void) throws {
    let target = library.appendingPathComponent("Input Methods/yappy.app", isDirectory: true)
    guard FileManager.default.fileExists(atPath: target.path) else {
      throw InstallError("No yappy installation found in your Library’s Input Methods folder.")
    }
    let build = try verify(target)
    try prepare(target, build)
    guard try verify(target) == build else {
      throw InstallError("yappy changed during uninstall. Please try again.")
    }
    try trash(target)
  }
}
