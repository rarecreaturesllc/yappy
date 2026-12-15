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
  @ObservedObject var session: Session
  @ObservedObject var history: History
  @ObservedObject var navigation: Navigation
  let updates: SPUStandardUpdaterController?
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 5) {
          Pup().frame(width: 48, height: 48).background(
            Circle().fill(scheme == .dark ? lilac : .clear))
          Text("yappy").font(.system(size: 30, weight: .black, design: .rounded)).tracking(-1)
        }.padding(.bottom, 18)
        ForEach(Page.allCases, id: \.self) { page in
          Button {
            navigation.page = page
          } label: {
            HStack(spacing: 9) {
              Image(systemName: page.icon).frame(width: 20)
              Text(page.rawValue).font(.system(size: 14, weight: .semibold, design: .rounded))
              Spacer()
            }.padding(10).background(
              navigation.page == page ? lilac.opacity(scheme == .dark ? 0.24 : 0.8) : .clear,
              in: RoundedRectangle(cornerRadius: 12)
            ).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(navigation.page == page ? .isSelected : [])
        }
        Spacer()
        Button {
          updates?.checkForUpdates(nil)
        } label: {
          Label("Check for Updates…", systemImage: "arrow.triangle.2.circlepath").font(
            .system(size: 12, weight: .medium))
        }.buttonStyle(.plain)
        Text(
          "Version "
            + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.6")
        ).font(.caption).foregroundStyle(.secondary)
      }.padding(.horizontal, 14).padding(.top, 48).padding(.bottom, 23).frame(width: 177)
        .background(scheme.sidebar)
      Group {
        switch navigation.page {
        case .home: Home(session: session)
        case .insertion: InsertionPage()
        case .history: HistoryPage(history: history)
        case .settings: Preferences(updates: updates)
        }
      }.frame(width: 430, height: 590).clipped()
    }.foregroundStyle(scheme.text).background(scheme.canvas).tint(scheme.accent)
  }
}

struct Setting: View {
  @Environment(\.colorScheme) private var scheme
  let title: String
  @Binding var value: Bool
  init(_ title: String, _ value: Binding<Bool>) {
    self.title = title
    self._value = value
  }
  var body: some View {
    Button {
      value.toggle()
    } label: {
      HStack {
        Text(title).font(.system(size: 14, weight: .medium))
        Spacer()
        Capsule().fill(value ? scheme.accent : scheme.text.opacity(0.2)).frame(
          width: 38, height: 23
        )
        .overlay(alignment: value ? .trailing : .leading) {
          Circle().fill(value ? scheme.onAccent : .white).padding(3).shadow(
            color: ink.opacity(0.12), radius: 1, y: 1)
        }
      }.frame(height: 34).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityValue(value ? "On" : "Off")
  }
}

struct Preferences: View {
  @Environment(\.colorScheme) private var scheme
  let updates: SPUStandardUpdaterController?
  @AppStorage("appearance") private var appearance = Appearance.system
  @AppStorage("hold") var hold = false
  @AppStorage("sounds") var sounds = false
  @AppStorage("compact") var compact = false
  @AppStorage("top") var top = false
  @AppStorage("openWindow") var openWindow = false
  @State var login = SMAppService.mainApp.status == .enabled
  @State var message = ""
  @State var automatic = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading("Settings")
      section("Appearance")
      HStack(spacing: 4) {
        ForEach(Appearance.allCases, id: \.self) { option in
          Button {
            appearance = option
            option.apply()
          } label: {
            Label(option.rawValue.capitalized, systemImage: option.icon)
              .font(.system(size: 13, weight: .semibold))
              .frame(maxWidth: .infinity).frame(height: 32).foregroundStyle(
                appearance == option ? ink : scheme.text
              )
              .background(
                appearance == option ? (scheme == .dark ? lilac : Color.white) : .clear,
                in: RoundedRectangle(cornerRadius: 8)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(appearance == option ? .isSelected : [])
        }
      }.padding(4).background(scheme.wash, in: RoundedRectangle(cornerRadius: 12))
      section("Dictation")
      Setting("Hold Option–Space to talk", $hold)
      Setting("Play sound on stop", $sounds)
      Setting("Hide live text", $compact)
      Setting("Show overlay at top", $top)
      section("App")
      Setting(
        "Open at login",
        Binding(
          get: { login },
          set: { enabled in
            do {
              if enabled {
                try SMAppService.mainApp.register()
              } else {
                try SMAppService.mainApp.unregister()
              }
              login = SMAppService.mainApp.status == .enabled
              message =
                SMAppService.mainApp.status == .requiresApproval
                ? "Allow yappy in System Settings → Login Items." : ""
            } catch { message = "Move yappy to Applications and try again." }
          }))
      Setting("Show window on startup", $openWindow)
      Setting("Check for updates automatically", $automatic)
        .onAppear { automatic = updates?.updater.automaticallyChecksForUpdates ?? false }
        .onChange(of: automatic) { _, value in
          updates?.updater.automaticallyChecksForUpdates = value
        }
      Text(message.isEmpty ? "Manage transcript retention in History." : message).foregroundStyle(
        .secondary
      ).font(.callout).padding(.top, 13)
      Spacer()
    }.padding(.horizontal, 28)
  }
  func section(_ name: String) -> some View {
    HStack {
      Text(name.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1).foregroundStyle(
        .secondary)
      Rectangle().fill(scheme.text.opacity(0.12)).frame(height: 1)
    }.padding(.top, 21).padding(.bottom, 5)
  }
}

func heading(_ name: String) -> some View {
  Text(name).font(.system(size: 29, weight: .bold, design: .rounded)).padding(.top, 51)
}

struct HistoryPage: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var history: History
  @State var copied: UUID?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline) {
        heading("History")
        Spacer()
        Button("Delete All", role: .destructive) { history.clear() }
          .buttonStyle(.plain).foregroundStyle(
            scheme == .dark
              ? Color(red: 1, green: 0.49, blue: 0.54) : Color(red: 0.7, green: 0.12, blue: 0.2)
          ).disabled(
            history.entries.isEmpty && history.problem == nil)
      }
      VStack(alignment: .leading, spacing: 10) {
        Text("Keep transcripts").fontWeight(.semibold)
        HStack(spacing: 3) {
          ForEach(Retention.allCases, id: \.self) { option in
            Button {
              history.set(option)
            } label: {
              Text(option.label).font(.system(size: 12, weight: .semibold)).frame(
                maxWidth: .infinity
              ).frame(height: 28).foregroundStyle(history.retention == option ? ink : scheme.text)
                .background(
                  history.retention == option ? (scheme == .dark ? lilac : Color.white) : .clear,
                  in: RoundedRectangle(cornerRadius: 7)
                ).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(
              history.retention == option ? .isSelected : [])
          }
        }.padding(4).background(scheme.wash, in: RoundedRectangle(cornerRadius: 10))
        Text("Shortening retention deletes older entries immediately. Off clears all history.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let problem = history.problem { Text(problem).foregroundStyle(.red) }
      Divider()
      if history.entries.isEmpty {
        VStack(spacing: 10) {
          Spacer()
          Pup().frame(width: 90, height: 90).background(
            Circle().fill(scheme == .dark ? lilac : .clear))
          Text(history.retention == .off ? "History is off" : "No transcripts yet").font(.headline)
          Text("Audio is never saved.").foregroundStyle(.secondary)
          Spacer()
        }.frame(maxWidth: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 15) {
            ForEach(history.entries) { entry in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.callout)
                    .foregroundStyle(.secondary)
                  Spacer()
                  Button {
                    let board = NSPasteboard.general
                    board.prepareForNewContents(with: .currentHostOnly)
                    if board.setString(entry.text, forType: .string) { copied = entry.id }
                  } label: {
                    Image(systemName: copied == entry.id ? "checkmark" : "doc.on.doc")
                  }.accessibilityLabel("Copy transcript")
                  Button {
                    history.remove(entry.id)
                  } label: {
                    Image(systemName: "trash")
                  }.accessibilityLabel("Delete transcript")
                }.buttonStyle(.plain)
                Text(entry.text).textSelection(.enabled).font(.system(size: 15)).lineSpacing(3)
                Divider()
              }
            }
          }.padding(.bottom, 16)
        }
      }
    }.padding(.horizontal, 28).onAppear { history.expire() }
  }
}

struct InsertionPage: View {
  @Environment(\.colorScheme) private var scheme
  @State private var ready = false
  @State private var tip = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      heading("Text insertion")
      VStack(alignment: .leading, spacing: 10) {
        Label(
          ready ? "Native input enabled" : "Enable native input",
          systemImage: ready ? "checkmark.circle.fill" : "keyboard"
        )
        .font(.system(size: 17, weight: .bold, design: .rounded))
        Text(
          ready
            ? "Finish with Return or Option–Space. yappy briefly switches input sources to insert at your cursor, then restores your keyboard."
            : "Place yappy.app in ~/Library/Input Methods, reopen it and enable the input source. Native insertion leaves your clipboard alone."
        )
        .fixedSize(horizontal: false, vertical: true)
        if !ready {
          HStack {
            Button("Enable input source") {
              tip = Insertion.shared.enable()
              refresh()
            }.buttonStyle(.plain).fontWeight(.semibold).padding(.horizontal, 12).padding(
              .vertical, 7
            ).background(scheme.raised, in: Capsule())
            Button("Keyboard settings") { openSettings("com.apple.Keyboard-Settings.extension") }
              .buttonStyle(.plain).foregroundStyle(scheme == .dark ? lilac : Color.indigo)
              .fontWeight(.medium)
          }
        }
        if !tip.isEmpty && !ready {
          Text(tip).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
        scheme.wash, in: RoundedRectangle(cornerRadius: 15))
      Label("Direct insertion only", systemImage: "character.cursor.ibeam").font(.headline)
      Text(
        "yappy sends the final transcript straight to your text field. It leaves your clipboard alone and keeps filler words the speech model recognizes."
      ).fixedSize(horizontal: false, vertical: true)
      Text("If a field is unavailable, click an editable field and choose Retry in the overlay.")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }.padding(.horizontal, 28).padding(.bottom, 15)
      .onAppear { refresh() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in refresh() }
  }

  func refresh() {
    ready = Insertion.shared.ready
  }
  func openSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
  }
}
