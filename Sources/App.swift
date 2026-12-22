import AVFoundation
import Carbon.HIToolbox
import Combine
import InputBridge
import ServiceManagement
import Sparkle
import Speech
import SwiftUI

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
  static func main() {
    // SMAppService.mainApp must run in the installed app's bundle.
    if CommandLine.arguments.dropFirst() == ["--disable-login-for-uninstall"] {
      let service = SMAppService.mainApp
      if service.status == .enabled || service.status == .requiresApproval {
        do { try service.unregister() } catch { exit(1) }
      }
      exit(0)
    }
    if CommandLine.arguments.dropFirst() == ["--check-audio"] {
      do { try AudioChecks.run() } catch {
        print(error)
        exit(1)
      }
      exit(0)
    }
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    // A user-pinned Dock tile can reopen an accessory without a switcher entry.
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }

  let session = Session()
  var item: NSStatusItem!
  var hotkey: EventHotKeyRef?
  private var installedHandler = false
  private var temporary: [UInt32: EventHotKeyRef] = [:]
  private var pressed: Set<UInt32> = []
  private var releaseTimers: [UInt32: Task<Void, Never>] = [:]
  lazy var history = History()
  lazy var updates = SPUStandardUpdaterController(
    startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
  let navigation = Navigation()
  private lazy var dogs = (0...MenuDog.steps).map(MenuDog.icon)
  private var motion = JawMotion()
  private var meterSubscription: AnyCancellable?

  var panel: NSPanel!
  var window: NSWindow!

  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.dropFirst() == ["--check-accessibility-service"] {
      exit(AccessibleReturn.checkService() ? 0 : 1)
    }
    if CommandLine.arguments.dropFirst() == ["--check-delivery"] {
      Task {
        do { try await DeliveryChecks.run(); exit(0) } catch { print(error); exit(1) }
      }
      return
    }
    if CommandLine.arguments.contains("--render") {
      render()
      exit(0)
    }
    if CommandLine.arguments.contains("--test-audio")
      || CommandLine.arguments.contains("--test-parakeet")
    {
      Task {
        do {
          if CommandLine.arguments.contains("--test-parakeet") {
            try await AudioChecks.parakeet(URL(fileURLWithPath: CommandLine.arguments.last!))
          } else {
            try await testAudio()
          }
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
      Task {
        do {
          try await testDeliveryPolling()
          exit(0)
        } catch {
          print("Delivery polling failed:", error)
          exit(1)
        }
      }
      return
    }
    UserDefaults.standard.register(defaults: [ReturnKey.setting: true])
    (Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system)
      .apply()
    Insertion.shared.start()
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(inputSourcesChanged),
      name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil)
    inputSourcesChanged()
    session.refreshInput()
    _ = updates
    NSApp.mainMenu = mainMenu()
    session.history = history
    session.warmModel()
    Task { await AccessibleReturn.refreshTrust() }
    session.showSetup = { [weak self] in self?.show() }
    session.showSettings = { [weak self] in self?.settings() }
    session.showInsertion = { [weak self] in self?.insertion() }
    session.hideDashboard = { [weak self] in self?.hideDashboard() }
    session.retryShortcut = { [weak self] in self?.register() }
    session.binding = .saved(in: .standard)
    session.chooseShortcut = { [weak self] in self?.register($0) }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(statusClick(_:))
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    item.button?.toolTip = "Show or hide yappy settings. Right-click for more options."
    meterSubscription = session.meter.$levels.sink { [weak self] levels in
      guard let self, self.session.phase == .listening,
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        self.motion.update(level: levels.last ?? 0)
      else { return }
      self.item.button?.image = self.dogs[self.motion.frame]
    }
    session.returnReleased = { [weak self] in
      guard let self else { return false }
      return self.temporary[2] == nil && self.temporary[3] == nil
    }
    panel = RecorderPanel(session: session)
    ReturnKey.shared.changed = { [weak self] in self?.updateTemporaryKeys() }
    session.changed = { [weak self] in self?.update() }
    register()
    update()
    if !session.prepared || !session.inputReady || !session.shortcut
      || UserDefaults.standard.bool(forKey: "openWindow")
    {
      show()
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
  }

  func register(_ requested: DictationShortcut? = nil) {
    let choice = requested ?? session.binding
    if hotkey != nil && choice == session.binding {
      session.shortcutIssue = nil
      return
    }
    guard !session.busy else { return }
    if !installedHandler {
      var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
        EventTypeSpec(eventClass: UInt32(kEventClassKeyboard), eventKind: UInt32($0))
      }
      let target = GetApplicationEventTarget()
      let result = InstallEventHandler(
        target,
        { _, event, ptr in
          guard let event, let ptr else { return OSStatus(eventNotHandledErr) }
          let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
          let app = Unmanaged<App>.fromOpaque(ptr).takeUnretainedValue()
          var key = EventHotKeyID()
          guard
            GetEventParameter(
              event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
              nil,
              MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x7961_7021
          else { return OSStatus(eventNotHandledErr) }
          let time = GetEventTime(event)
          MainActor.assumeIsolated {
            app.handleHotKey(key.id, down: down, at: time)
          }
          return noErr
        }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), nil)
      installedHandler = result == noErr
    }
    // Carbon normally broadcasts a global hot key to every registrant.
    // Claim this combination alone so a second launcher cannot steal focus
    // while yappy records. Keep the old key if a new choice is unavailable.
    var ref: EventHotKeyRef?
    guard installedHandler,
      RegisterEventHotKey(
        UInt32(kVK_Space), choice.carbonModifiers,
        EventHotKeyID(signature: 0x7961_7021, id: choice.eventID), GetApplicationEventTarget(),
        UInt32(kEventHotKeyExclusive), &ref) == noErr, let ref
    else {
      session.shortcut = hotkey != nil
      session.shortcutIssue = "\(choice.spokenName) is unavailable. Choose another shortcut."
      return
    }
    if let hotkey, UnregisterEventHotKey(hotkey) != noErr {
      UnregisterEventHotKey(ref)
      session.shortcutIssue = "Couldn’t change the shortcut. Try again."
      return
    }
    hotkey = ref
    session.gesture.reset(releaseKey: true)
    session.shortcutIssue = nil
    session.shortcut = true
    if session.binding != choice {
      session.binding = choice
      UserDefaults.standard.set(choice.rawValue, forKey: DictationShortcut.defaultsKey)
    }
  }

  // Register only specific shortcuts. Keep a held Return registered until its
  // key-up, so its auto-repeat cannot submit a message after dictation ends.
  private func handleHotKey(_ id: UInt32, down: Bool, at time: TimeInterval) {
    if id == session.binding.eventID, hotkey != nil {
      session.key(down: down, at: time)
      return
    }
    guard temporary[id] != nil else { return }
    if !down {
      releaseKey(id)
      return
    }
    guard pressed.insert(id).inserted else { return }
    releaseTimers[id] = Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { self?.releaseKey(id) }
    }
    switch id {
    case 2, 3: session.completeWithReturn()
    case 4: session.cancel()
    default: break
    }
  }

  private func releaseKey(_ id: UInt32) {
    pressed.remove(id)
    releaseTimers.removeValue(forKey: id)?.cancel()
    updateTemporaryKeys()
  }

  private func updateTemporaryKeys() {
    let recording = session.phase == .listening || session.phase == .preparing
    var unavailable = false
    for (id, code) in [(UInt32(2), kVK_Return), (3, kVK_ANSI_KeypadEnter), (4, kVK_Escape)] {
      let required =
        id == 4
        ? recording || session.phase == .finishing : recording && (!session.returnArmed || session.phase == .preparing)
      if required && temporary[id] == nil {
        var key: EventHotKeyRef?
        let result = RegisterEventHotKey(
          UInt32(code), 0, EventHotKeyID(signature: 0x7961_7021, id: id),
          GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &key)
        if result == noErr, let key {
          temporary[id] = key
        } else {
          unavailable = true
        }
      } else if !required, !pressed.contains(id), let key = temporary.removeValue(forKey: id) {
        UnregisterEventHotKey(key)
      }
    }
    if session.keysUnavailable != unavailable { session.keysUnavailable = unavailable }
  }

  func update() {
    let recording = session.phase == .listening
    if !recording {
      ReturnKey.shared.stop()
      if session.phase == .preparing { hideDashboard() }
      session.returnPending = false
    }
    updateTemporaryKeys()
    motion = JawMotion()
    item.button?.image = dogs[0]
    item.button?.title = recording ? " •" : ""
    item.button?.setAccessibilityLabel(recording ? "yappy recording" : "yappy")
    if session.phase == .ready || session.phase == .loading {
      panel.orderOut(nil)
      return
    }
    if !panel.isVisible,
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    {
      let position = RecorderPosition(visible: screen.visibleFrame, size: panel.frame.size)
      panel.setFrameOrigin(position.origin())
      panel.orderFrontRegardless()
    }
  }

  static func showsMenu(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> Bool {
    type == .rightMouseUp || (type == .leftMouseUp && modifiers.contains(.control))
  }

  @objc private func statusClick(_ button: NSStatusBarButton) {
    guard let event = NSApp.currentEvent,
      Self.showsMenu(event.type, modifiers: event.modifierFlags)
    else {
      if !dismissFrontSettings(keyWindow: NSApp.isActive ? NSApp.keyWindow : nil) { settings() }
      return
    }
    let menu = statusMenu(canCheck: updates.updater.canCheckForUpdates)
    NSMenu.popUpContextMenu(menu, with: event, for: button)
  }

  func dismissFrontSettings(keyWindow: NSWindow?) -> Bool {
    // isVisible stays true even when another app completely covers the dashboard.
    guard let window, window === keyWindow, navigation.page == .settings,
      window.isVisible, window.isOnActiveSpace, !window.isMiniaturized
    else { return false }
    window.close()
    return true
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    item.action != #selector(check) || updates.updater.canCheckForUpdates
  }

  func mainMenu() -> NSMenu {
    let bar = NSMenu()
    let app = statusMenu(canCheck: true)
    app.autoenablesItems = true
    app.insertItem(withTitle: "Hide yappy", action: #selector(NSApplication.hide(_:)),
                   keyEquivalent: "h", at: app.numberOfItems - 1)
    bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app

    let file = NSMenu(title: "File")
    file.addItem(withTitle: "Show yappy", action: #selector(show), keyEquivalent: "0").target = self
    file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file

    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
    return bar
  }

  func statusMenu(canCheck: Bool) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ name: String, _ action: Selector, _ key: String = "") {
      let row = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
      row.target = self
    }
    add("Settings…", #selector(settings), ",")
    add("Check for Updates…", #selector(check))
    menu.items.last?.isEnabled = canCheck
    menu.addItem(.separator())
    // Let applicationWillTerminate preserve a finished transcript. A quit
    // request is not an explicit discard, and AppKit may cancel termination.
    menu.addItem(withTitle: "Quit yappy", action: #selector(NSApplication.terminate(_:)),
                 keyEquivalent: "q").target = NSApp
    return menu
  }

  private func hideDashboard() {
    guard window?.isVisible == true else { return }
    window.orderOut(nil)
    if NSApp.isActive { NSApp.hide(nil) }
  }

  // macOS can turn its global keyboard menu back on when the second
  // source is enabled. Apply the setup default once, then respect changes.
  @objc private func inputSourcesChanged() {
    let defaults = UserDefaults.standard
    let key = "didSetUpInputMenu"
    guard !defaults.bool(forKey: key), Insertion.shared.ready else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      guard !defaults.bool(forKey: key), Insertion.shared.ready else { return }
      let domain = "com.apple.TextInputMenu" as CFString
      CFPreferencesSetAppValue("visible" as CFString, kCFBooleanFalse, domain)
      if CFPreferencesAppSynchronize(domain) { defaults.set(true, forKey: key) }
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    if !session.busy { session.refreshInput() }
  }

  func applicationWillTerminate(_ notification: Notification) {
    session.stopAndFlush()
    if let hotkey { UnregisterEventHotKey(hotkey) }
    for key in temporary.values { UnregisterEventHotKey(key) }
  }

  @objc func willSleep() { session.stopAndFlush() }

  @objc func wake() {
    Insertion.shared.invalidateConnection()
    session.gesture.reset(releaseKey: true)
    for id in pressed { releaseKey(id) }
    if !session.shortcut { register() }
    session.refreshInput()
    history.expire()
  }
  @objc func check() { updates.checkForUpdates(nil) }
  @objc func insertion() { open(.insertion) }
  @objc func settings() { open(.settings) }
  @objc func show() { open(.home) }
  func open(_ page: Page) {
    session.refreshInput()
    navigation.page = page
    history.expire()
    if window == nil {
      window = NSWindow(
        contentViewController: NSHostingController(
          rootView: Dashboard(
            session: session, history: history, navigation: navigation, updates: updates)))
      window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
      window.collectionBehavior.insert(.moveToActiveSpace)
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.title = "yappy"
      window.isReleasedWhenClosed = false
      window.center()
    }
    if NSApp.isHidden { NSApp.unhide(nil) }
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    // The input connection can trigger a delayed reopen after focus returns.
    // Opening the dashboard then would take the destination away again.
    if !session.busy {
      open(window == nil ? .home : navigation.page)
    }
    return false
  }
}
