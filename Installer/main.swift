import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)

func showError(_ error: Error) {
  let alert = NSAlert(error: error)
  alert.runModal()
}

let prompt = NSAlert()
prompt.messageText = "Install yappy?"
prompt.informativeText = """
yappy will be installed in your Library’s Input Methods folder and open automatically. Setup hides the macOS Input menu for all keyboards. You can show it again in Keyboard settings.

In yappy, download Parakeet V3. Then choose Enable input source under Insertion and approve the macOS prompt.
"""
prompt.addButton(withTitle: "Install")
prompt.addButton(withTitle: "Cancel")
guard prompt.runModal() == .alertFirstButtonReturn else { exit(0) }

do {
  guard NSRunningApplication.runningApplications(withBundleIdentifier: Installer.identifier).isEmpty else {
    throw InstallError("Quit yappy from its menu bar icon, then run Install yappy again.")
  }
  guard let archive = Bundle.main.url(forResource: "yappy", withExtension: "zip") else {
    throw InstallError("Missing yappy archive. Download a fresh disk image and try again.")
  }
  let target = try Installer(archive: archive, library: FileManager.default
    .urls(for: .libraryDirectory, in: .userDomainMask)[0]).install()
  NSWorkspace.shared.openApplication(at: target, configuration: .init()) { _, error in
    DispatchQueue.main.async {
      if let error {
        NSWorkspace.shared.activateFileViewerSelecting([target])
        showError(error)
      }
      app.terminate(nil)
    }
  }
  app.run()
} catch {
  showError(error)
  exit(1)
}
