import AVFoundation
import Carbon.HIToolbox
import InputBridge
import Sparkle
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
  var temporary: [EventHotKeyRef] = []
  lazy var history = History()
  lazy var updates = SPUStandardUpdaterController(
    startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
  let navigation = Navigation()
  lazy var dog = dogIcon()
  func dogIcon() -> NSImage {
    let renderer = ImageRenderer(
      content: Pup(template: true).frame(width: 22, height: 22))
    renderer.scale = 3
    let image = renderer.nsImage!
    image.isTemplate = true
    return image
  }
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
    if CommandLine.arguments.contains("--check-input") {
      YapCheck { self.testInput() }
      exit(0)
    }
    (Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system)
      .apply()
    Insertion.shared.start()
    _ = updates
    session.history = history
    session.warmModel()
    session.showSetup = { [weak self] in self?.show() }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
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
    if !session.prepared || !session.shortcut || UserDefaults.standard.bool(forKey: "openWindow") {
      show()
    }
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
        var key = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x7961_7021
        else { return OSStatus(eventNotHandledErr) }
        let id = key.id
        MainActor.assumeIsolated {
          switch id {
          case 1: session.key(down: down)
          case 2, 3: if down { session.complete() }
          case 4: if down { session.cancel() }
          default: break
          }
        }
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
    let active = recording || session.phase == .preparing
    if active && temporary.isEmpty {
      session.keysUnavailable = false
      for (id, code) in [(2, kVK_Return), (3, kVK_ANSI_KeypadEnter), (4, kVK_Escape)] {
        var key: EventHotKeyRef?
        let result = RegisterEventHotKey(
          UInt32(code), 0, EventHotKeyID(signature: 0x7961_7021, id: UInt32(id)),
          GetApplicationEventTarget(), 0, &key)
        if result == noErr, let key {
          temporary.append(key)
        } else {
          session.keysUnavailable = true
        }
      }
    } else if !active {
      for key in temporary { UnregisterEventHotKey(key) }
      temporary.removeAll()
    }
    item.button?.image = dog
    item.button?.title = recording ? " •" : ""
    item.button?.setAccessibilityLabel(recording ? "yappy recording" : "yappy")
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
      panel.setFrameOrigin(
        NSPoint(
          x: f.midX - 207, y: UserDefaults.standard.bool(forKey: "top") ? f.maxY - 198 : f.minY + 24
        ))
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
      add(session.phase == .listening ? "Finish dictation" : "Start dictation", #selector(toggle))
    }
    if session.busy {
      add(session.phase == .loading ? "Cancel download" : "Discard", #selector(discard))
    }
    menu.addItem(.separator())
    add("Text Insertion…", #selector(insertion))
    add("History…", #selector(recent))
    add("Settings…", #selector(settings), ",")
    add("Check for Updates…", #selector(check))
    menu.items.last?.isEnabled = updates.updater.canCheckForUpdates
    menu.addItem(.separator())
    add("Quit yappy", #selector(quit), "q")
  }

  @objc func wake() { history.expire() }
  @objc func check() { updates.checkForUpdates(nil) }
  @objc func insertion() { open(.insertion) }
  @objc func recent() { open(.history) }
  @objc func settings() { open(.settings) }
  @objc func show() { open(.home) }
  func open(_ page: Page) {
    navigation.page = page
    history.expire()
    if window == nil {
      window = NSWindow(
        contentViewController: NSHostingController(
          rootView: Dashboard(
            session: session, history: history, navigation: navigation, updates: updates)))
      window.styleMask = [.titled, .closable, .fullSizeContentView]
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.title = "yappy"
      window.isReleasedWhenClosed = false
      window.center()
    }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)

  }
  @objc func toggle() { session.toggle() }
  @objc func discard() { session.cancel() }
  @objc func quit() {
    discard()
    NSApp.terminate(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if session.phase != .finishing { show() }
    return true
  }
}
