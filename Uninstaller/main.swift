import AppKit
import Carbon.HIToolbox

func enabledSource() -> TISInputSource? {
  let properties = [
    kTISPropertyBundleID as String: Installer.identifier,
    kTISPropertyInputSourceID as String: Installer.identifier,
  ] as CFDictionary
  let sources = TISCreateInputSourceList(properties, false)?.takeRetainedValue() as? [TISInputSource]
  return sources?.first
}

func disableSource() throws {
  guard let source = enabledSource() else { return }
  let failure = InstallError("Remove yappy in System Settings → Keyboard → Text Input → Edit, then try again.")
  if let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), CFEqual(current, source) {
    guard let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      TISSelectInputSource(layout) == noErr else { throw failure }
  }
  guard TISDisableInputSource(source) == noErr, enabledSource() == nil else { throw failure }
}

func prepare(_ target: URL, _ build: Int) throws {
  let running = NSRunningApplication.runningApplications(withBundleIdentifier: Installer.identifier)
  guard running.allSatisfy({ $0.bundleURL?.standardizedFileURL.path == target.standardizedFileURL.path }) else {
    throw InstallError("Quit other copies of yappy and try again.")
  }
  try disableSource()
  for app in running where !app.isTerminated {
    app.terminate()
    let deadline = Date().addingTimeInterval(5)
    while !app.isTerminated && Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    guard app.isTerminated else { throw InstallError("Quit yappy and try again.") }
  }
  // Older versions don't recognize this argument and would launch normally.
  if build >= 24 {
    let tool = Process()
    tool.executableURL = target.appendingPathComponent("Contents/MacOS/yappy")
    tool.arguments = ["--disable-login-for-uninstall"]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else {
      throw InstallError("Turn off Open at Login in yappy and try again.")
    }
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
let prompt = NSAlert()
prompt.messageText = "Uninstall yappy?"
prompt.informativeText = """
Finish any dictation first. This will disable yappy’s keyboard input source, quit yappy and move it to the Trash. Your settings, history and speech model will stay on this Mac.

If you use a version before 0.5.8, turn off Open at Login in yappy first.
"""
prompt.addButton(withTitle: "Cancel")
prompt.addButton(withTitle: "Uninstall").hasDestructiveAction = true
guard prompt.runModal() == .alertSecondButtonReturn else { exit(0) }

do {
  let fm = FileManager.default
  let library = try fm.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
  try Uninstaller(library: library).remove(prepare: prepare) { target in
    try fm.trashItem(at: target, resultingItemURL: nil)
  }
  let done = NSAlert()
  done.messageText = "yappy moved to the Trash"
  done.runModal()
} catch {
  NSAlert(error: error).runModal()
  exit(1)
}
