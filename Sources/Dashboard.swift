import ServiceManagement
import Sparkle
import SwiftUI

enum Page: String, CaseIterable {
  case home = "Dictation"
  case insertion = "Insertion"
  case history = "History"
  case settings = "Settings"
  var icon: String {
    switch self {
    case .home: "waveform"
    case .insertion: "character.cursor.ibeam"
    case .history: "clock.arrow.circlepath"
    case .settings: "slider.horizontal.3"
    }
  }
}

@MainActor final class Navigation: ObservableObject {
  @Published var page = Page.home
}

struct Dashboard: View {
  @Environment(\.colorScheme) private var scheme
  let session: Session
  let history: History
  @ObservedObject var navigation: Navigation
  let updates: SPUStandardUpdaterController?

  var body: some View {
    HStack(spacing: 0) {
      Sidebar(navigation: navigation, updates: updates)
      Group {
        switch navigation.page {
        case .home: Home(session: session)
        case .insertion: InsertionPage(session: session)
        case .history: HistoryPage(history: history, session: session)
        case .settings: Preferences(updates: updates) { navigation.page = .history }
        }
      }.frame(width: 430, height: 590).clipped()
    }.foregroundStyle(scheme.text).background(scheme.canvas).tint(scheme.accent)
  }
}

private struct Sidebar: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var navigation: Navigation
  let updates: SPUStandardUpdaterController?
  @State private var hovered: Page?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        Pup().frame(width: 48, height: 48).background(
          Circle().fill(scheme == .dark ? lilac : .clear))
        Text("yappy").font(.system(size: 30, weight: .black, design: .rounded)).tracking(-1)
      }.padding(.bottom, 18)
      ForEach(Page.allCases, id: \.self) { page in
        let selected = navigation.page == page
        Button {
          navigation.page = page
        } label: {
          HStack(spacing: 9) {
            Image(systemName: page.icon).font(.system(size: 15, weight: .medium))
              .frame(width: 20).accessibilityHidden(true)
            Text(page.rawValue).font(.system(size: 14, weight: .semibold, design: .rounded))
            Spacer()
          }
          .padding(10)
          .background(
            selected
              ? lilac.opacity(scheme == .dark ? 0.27 : 0.80)
              : (hovered == page ? scheme.text.opacity(0.06) : .clear),
            in: RoundedRectangle(cornerRadius: 12)
          ).contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .onHover { inside in
          if inside { hovered = page } else if hovered == page { hovered = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
      Spacer()
      Button {
        updates?.checkForUpdates(nil)
      } label: {
        Label("Check for Updates…", systemImage: "arrow.triangle.2.circlepath")
          .font(.system(size: 12, weight: .semibold))
          .frame(height: 24).contentShape(Rectangle())
      }.buttonStyle(Pressable())
      if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
        Text("Version \(version)").font(.caption).foregroundStyle(scheme.detail)
      }
    }
    .padding(.horizontal, 14).padding(.top, 48).padding(.bottom, 23)
    .frame(width: 177).background(scheme.sidebar)
  }
}

func heading(_ name: String) -> some View {
  Text(name).font(.system(size: 29, weight: .bold, design: .rounded))
    .padding(.top, 46).accessibilityAddTraits(.isHeader)
}

struct Segments<Value: Hashable, Content: View>: View {
  @Environment(\.colorScheme) private var scheme
  let options: [Value]
  let selected: Value
  let choose: (Value) -> Void
  let content: (Value) -> Content

  var body: some View {
    HStack(spacing: 3) {
      ForEach(options, id: \.self) { option in
        let picked = selected == option
        Button {
          if !picked { choose(option) }
        } label: {
          content(option)
            .frame(maxWidth: .infinity).frame(height: 29)
            .foregroundStyle(picked ? ink : scheme.text)
            .background(
              picked ? (scheme == .dark ? lilac : Color.white) : .clear,
              in: RoundedRectangle(cornerRadius: 8)
            ).contentShape(Rectangle())
        }.buttonStyle(Pressable()).accessibilityAddTraits(picked ? .isSelected : [])
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .padding(4).background(scheme.wash, in: RoundedRectangle(cornerRadius: 12))
  }
}

private struct Setting: View {
  @Environment(\.colorScheme) private var scheme
  let title: String
  let symbol: String
  @Binding var value: Bool

  init(_ title: String, symbol: String, _ value: Binding<Bool>) {
    self.title = title
    self.symbol = symbol
    self._value = value
  }

  var body: some View {
    Button {
      value.toggle()
    } label: {
      HStack(spacing: 9) {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium))
          .frame(width: 20).foregroundStyle(scheme.highlight)
        Text(title).font(.system(size: 14, weight: .medium))
        Spacer()
        Capsule().fill(value ? scheme.accent : scheme.text.opacity(0.24)).frame(
          width: 36, height: 21
        )
        .overlay(alignment: value ? .trailing : .leading) {
          Circle().fill(value ? scheme.onAccent : .white).padding(3).shadow(
            color: ink.opacity(0.12), radius: 1, y: 1)
        }
      }.frame(height: 34).contentShape(Rectangle())
    }
    .buttonStyle(Pressable())
    .accessibilityRepresentation { Toggle(title, isOn: $value) }
  }
}

extension GestureState.Mode {
  fileprivate var title: String {
    switch self {
    case .toggle: "Toggle"
    case .hold: "Hold"
    case .auto: "Auto"
    }
  }

  fileprivate var hint: String {
    switch self {
    case .toggle: "Tap to start. Tap again or press Return to insert."
    case .hold: "Hold while you speak. Release to insert."
    case .auto: "Tap to toggle or hold and release to insert."
    }
  }
}

private struct Preferences: View {
  @Environment(\.colorScheme) private var scheme
  let updates: SPUStandardUpdaterController?
  let openHistory: () -> Void
  @AppStorage("appearance") private var appearance = Appearance.system
  @AppStorage("hold") private var hold = false
  @AppStorage("adaptiveHold") private var auto = false
  @AppStorage("sounds") private var sounds = false
  @AppStorage("compact") private var compact = false
  @AppStorage("top") private var top = false
  @AppStorage("openWindow") private var openWindow = false
  @State private var login = SMAppService.mainApp.status
  @State private var loginError = ""
  @State private var automatic = false

  private var mode: GestureState.Mode { auto ? .auto : (hold ? .hold : .toggle) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading("Settings")
      section("Appearance")
      Segments(
        options: Appearance.allCases, selected: appearance,
        choose: { option in
          appearance = option
          option.apply()
        }
      ) { option in
        Label(option.rawValue.capitalized, systemImage: option.icon)
      }
      section("Option–Space")
      Segments(
        options: [.toggle, .hold, .auto], selected: mode,
        choose: { option in
          hold = option == .hold
          auto = option == .auto
        }
      ) { option in
        Text(option.title).help(option.hint)
      }
      Text(mode.hint).foregroundStyle(scheme.detail).padding(.top, 7).padding(.bottom, 8)
      Setting("Play sound on stop", symbol: "speaker.wave.2", $sounds)
      Setting("Hide live text", symbol: "text.bubble", $compact)
        .help("Skip live transcription and show only the timer and waveform while you speak.")
      Setting("Show overlay at top", symbol: "rectangle.tophalf.inset.filled", $top)
      section("App")
      Setting(
        "Open at login", symbol: "power",
        Binding(get: { login == .enabled || login == .requiresApproval }, set: setLogin))
      Setting("Show window on startup", symbol: "macwindow", $openWindow)
      Setting(
        "Check for updates automatically", symbol: "arrow.triangle.2.circlepath",
        Binding(
          get: { automatic },
          set: { enabled in
            updates?.updater.automaticallyChecksForUpdates = enabled
            automatic = updates?.updater.automaticallyChecksForUpdates ?? false
          }))
      Spacer(minLength: 8)
      Group {
        if login == .requiresApproval {
          Button("Allow yappy in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        } else {
          Button(action: openHistory) {
            Label("Manage transcript history", systemImage: "clock.arrow.circlepath")
          }
        }
      }
      .buttonStyle(Pressable()).fontWeight(.semibold)
      .foregroundStyle(scheme.highlight).padding(.bottom, 23)
    }
    .padding(.horizontal, 28)
    .onAppear { refresh() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in refresh() }
    .alert(
      "Couldn’t change Open at Login",
      isPresented: Binding(
        get: { !loginError.isEmpty }, set: { if !$0 { loginError = "" } }
      )
    ) {
      Button("OK") { loginError = "" }
    } message: {
      Text(loginError)
    }
  }

  private func refresh() {
    login = SMAppService.mainApp.status
    automatic = updates?.updater.automaticallyChecksForUpdates ?? false
  }

  private func setLogin(_ enabled: Bool) {
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch { loginError = error.localizedDescription }
    login = SMAppService.mainApp.status
  }

  private func section(_ name: String) -> some View {
    HStack {
      Text(name.uppercased()).font(.system(size: 11, weight: .bold))
        .tracking(1).foregroundStyle(scheme.detail).accessibilityAddTraits(.isHeader)
      Rectangle().fill(scheme.hairline).frame(height: 1)
    }.padding(.top, 18).padding(.bottom, 7)
  }
}

private struct InsertionPage: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var session: Session
  @State private var tip = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      heading("Text insertion")
      ViewThatFits(in: .vertical) {
        instructions.fixedSize(horizontal: false, vertical: true)
        ScrollView { instructions }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 28).padding(.bottom, 18)
    .onAppear { session.refreshInput() }
  }

  private var instructions: some View {
    VStack(alignment: .leading, spacing: 19) {
      VStack(alignment: .leading, spacing: 10) {
        Label(
          session.inputReady ? "Native input is ready" : "Enable native input",
          systemImage: session.inputReady ? "checkmark.circle.fill" : "keyboard"
        ).font(.system(size: 17, weight: .bold, design: .rounded))
        if session.inputReady {
          Text("Keep your usual keyboard selected. yappy switches back after inserting your words.")
          Text(
            "Still seeing “yap”? Reopen your editor. If the old name remains, log out and back in."
          )
          .font(.callout).foregroundStyle(scheme.detail)
        } else {
          Text(
            "Open yappy.app from ~/Library/Input Methods, then allow macOS to enable the yappy input source."
          )
          Button {
            tip = Insertion.shared.enable()
            session.refreshInput()
          } label: {
            Text("Enable input source").fontWeight(.semibold).foregroundStyle(scheme.onAccent)
              .padding(.horizontal, 15).frame(height: 32)
              .background(scheme.accent, in: Capsule()).contentShape(Capsule())
          }.buttonStyle(Pressable()).disabled(session.busy)
          if !tip.isEmpty { Text(tip).fontWeight(.medium) }
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background(scheme.wash, in: RoundedRectangle(cornerRadius: 16))
      detail(
        "Direct to your cursor", symbol: "character.cursor.ibeam",
        text:
          "yappy ignores ordinary keystrokes and leaves your clipboard alone. It works without Accessibility or Input Monitoring access."
      )
      detail(
        "If a field doesn’t accept text", symbol: "arrow.clockwise",
        text:
          "Check for the transcript first. If it’s missing, click an editable field and choose Retry in the overlay."
      )
      detail(
        "Show just the dog in the menu bar", symbol: "menubar.rectangle",
        text:
          "To hide the “A”, go to Keyboard → Text Input → Edit. Turn off “Show Input menu in menu bar” and keep yappy enabled."
      )
      Button {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        {
          NSWorkspace.shared.open(url)
        }
      } label: {
        Label("Open Keyboard Settings…", systemImage: "gearshape")
          .fontWeight(.semibold).foregroundStyle(scheme.highlight)
      }.buttonStyle(Pressable())
    }.lineSpacing(2)
  }

  private func detail(_ title: String, symbol: String, text: String) -> some View {
    HStack(alignment: .top, spacing: 9) {
      Image(systemName: symbol).font(.system(size: 15, weight: .medium))
        .foregroundStyle(scheme.highlight).frame(width: 20).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 14, weight: .semibold))
        Text(text).foregroundStyle(scheme.detail)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}
