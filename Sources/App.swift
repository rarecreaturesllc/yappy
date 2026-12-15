import AVFoundation
import Carbon.HIToolbox
import Speech
import SwiftUI

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
  static func main() {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }

  let session = Session()
  var item: NSStatusItem!
  var hotkey: EventHotKeyRef?
  var panel: NSPanel!
  var window: NSWindow!

  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--render") {
      render()
      exit(0)
    }
    if CommandLine.arguments.contains("--test-audio") {
      Task {
        do {
          try await testAudio()
          exit(0)
        } catch {
          print(error)
          exit(1)
        }
      }
      return
    }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.menu = NSMenu()
    item.menu?.delegate = self
    panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 414, height: 174),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.hidesOnDeactivate = false
    panel.contentView = NSHostingView(rootView: Overlay(session: session))
    session.changed = { [weak self] in self?.update() }
    register()
    update()
    if !UserDefaults.standard.bool(forKey: "introduced") || !session.shortcut { show() }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(discard), name: NSWorkspace.willSleepNotification, object: nil)
  }

  func register() {
    var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: UInt32(kEventClassKeyboard), eventKind: UInt32($0))
    }
    let target = GetApplicationEventTarget()
    let result = InstallEventHandler(
      target,
      { _, event, ptr in
        guard let event, let ptr else { return OSStatus(eventNotHandledErr) }
        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        let session = Unmanaged<Session>.fromOpaque(ptr).takeUnretainedValue()
        MainActor.assumeIsolated { session.key(down: down) }
        return noErr
      }, 2, &events, Unmanaged.passUnretained(session).toOpaque(), nil)
    session.shortcut =
      result == noErr
      && RegisterEventHotKey(
        UInt32(kVK_Space), UInt32(optionKey),
        EventHotKeyID(signature: 0x7961_7021, id: 1), target, 0, &hotkey) == noErr
  }

  func update() {
    let recording = session.phase == .listening
    let symbol = recording ? "waveform.circle.fill" : "waveform"
    item.button?.image = NSImage(
      systemSymbolName: symbol, accessibilityDescription: recording ? "yap recording" : "yap")
    if session.phase == .ready || session.phase == .loading {
      panel.orderOut(nil)
      return
    }
    if session.phase == .preparing { window?.orderOut(nil) }
    if !panel.isVisible,
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    {
      let f = screen.visibleFrame
      panel.setFrameOrigin(NSPoint(x: f.midX - 207, y: f.minY + 24))
      panel.orderFrontRegardless()
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.autoenablesItems = false
    func add(_ name: String, _ action: Selector, _ key: String = "") {
      let row = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
      row.target = self
    }
    if session.phase == .listening || !session.busy {
      add(session.phase == .listening ? "Stop and copy" : "Start dictation", #selector(toggle))
    }
    if session.busy && session.phase != .loading { add("Discard", #selector(discard)) }
    menu.addItem(.separator())
    add("Open yap…", #selector(show), ",")
    add("Quit yap", #selector(quit), "q")
  }

  @objc func show() {
    if window == nil {
      window = NSWindow(
        contentViewController: NSHostingController(rootView: Home(session: session)))
      window.styleMask = [.titled, .closable, .fullSizeContentView]
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.title = "yap"
      window.isReleasedWhenClosed = false
      window.center()
    }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    UserDefaults.standard.set(true, forKey: "introduced")
  }
  @objc func toggle() { session.toggle() }
  @objc func discard() { session.cancel() }
  @objc func quit() {
    discard()
    NSApp.terminate(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
}
