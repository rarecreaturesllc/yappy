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
  @ObservedObject var session: Session
  @ObservedObject var history: History
  @ObservedObject var navigation: Navigation
  let updates: SPUStandardUpdaterController?
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 5) {
          Pup().frame(width: 48, height: 48)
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
              navigation.page == page ? lilac.opacity(0.8) : .clear,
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
            + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.1")
        ).font(.caption).foregroundStyle(.secondary)
      }.padding(.horizontal, 14).padding(.top, 48).padding(.bottom, 23).frame(width: 177)
        .background(Color(red: 0.94, green: 0.93, blue: 0.97))
      Group {
        switch navigation.page {
        case .home: Home(session: session)
        case .insertion: InsertionPage()
        case .history: HistoryPage(history: history)
        case .settings: Preferences(updates: updates)
        }
      }.frame(width: 430, height: 590).clipped()
    }.foregroundStyle(ink).background(paper).preferredColorScheme(.light).tint(ink)
  }
}

struct Setting: View {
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
        Capsule().fill(value ? ink : ink.opacity(0.2)).frame(width: 38, height: 23)
          .overlay(alignment: value ? .trailing : .leading) {
            Circle().fill(.white).padding(3).shadow(color: ink.opacity(0.12), radius: 1, y: 1)
          }
      }.frame(height: 34).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityValue(value ? "On" : "Off")
  }
}

struct Preferences: View {
  let updates: SPUStandardUpdaterController?
  @AppStorage("hold") var hold = false
  @AppStorage("sounds") var sounds = false
  @AppStorage("compact") var compact = false
  @AppStorage("top") var top = false
  @AppStorage("clean") var clean = false
  @AppStorage("space") var space = false
  @AppStorage("openWindow") var openWindow = false
  @State var login = SMAppService.mainApp.status == .enabled
  @State var message = ""
  @State var automatic = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading("Settings")
      section("Dictation")
      Setting("Hold Option–Space to talk", $hold)
      Setting("Play sound on stop", $sounds)
      Setting("Hide live text", $compact)
      Setting("Show overlay at top", $top)
      section("Text")
      Setting("Remove “um”, “uh” and “erm”", $clean)
      Setting("Add a trailing space", $space)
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
      Rectangle().fill(ink.opacity(0.12)).frame(height: 1)
    }.padding(.top, 21).padding(.bottom, 5)
  }
}

func heading(_ name: String) -> some View {
  Text(name).font(.system(size: 29, weight: .bold, design: .rounded)).padding(.top, 51)
}

struct HistoryPage: View {
  @ObservedObject var history: History
  @State var copied: UUID?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline) {
        heading("History")
        Spacer()
        Button("Delete All", role: .destructive) { history.clear() }
          .buttonStyle(.plain).foregroundStyle(Color(red: 0.7, green: 0.12, blue: 0.2)).disabled(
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
              ).frame(height: 28)
                .background(
                  history.retention == option ? .white : .clear,
                  in: RoundedRectangle(cornerRadius: 7)
                ).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(
              history.retention == option ? .isSelected : [])
          }
        }.padding(4).background(lilac.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
        Text("Shortening retention deletes older entries immediately. Off clears all history.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let problem = history.problem { Text(problem).foregroundStyle(.red) }
      Divider()
      if history.entries.isEmpty {
        VStack(spacing: 10) {
          Spacer()
          Pup().frame(width: 90, height: 90)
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
  @State private var ready = false
  @State private var tip = ""
  @State private var allowed: [String] = []
  @State private var names: [String: String] = [:]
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
            ).background(.white, in: Capsule())
            Button("Keyboard settings") { openSettings("com.apple.Keyboard-Settings.extension") }
              .buttonStyle(.plain).foregroundStyle(Color.indigo).fontWeight(.medium)
          }
        }
        if !tip.isEmpty && !ready {
          Text(tip).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
        lilac.opacity(0.32), in: RoundedRectangle(cornerRadius: 15))
      if #available(macOS 27.3, *) {
        Text("Per-app paste").font(.system(size: 17, weight: .bold, design: .rounded))
        Text(
          "Only add an app if native input fails there. yappy will use the clipboard and send ⌘V to that app instead. In Privacy & Security, choose only that app for System & App Protection Override."
        ).fixedSize(horizontal: false, vertical: true)
        HStack {
          Menu("Add open app…") {
            ForEach(names.keys.sorted().filter { !allowed.contains($0) }, id: \.self) { id in
              Button(names[id] ?? id) {
                allowed.append(id)
                save()
              }
            }
          }.frame(width: 155)
          Button("Privacy & Security") {
            openSettings("com.apple.settings.PrivacySecurity.extension")
          }.buttonStyle(.plain).foregroundStyle(Color.indigo).fontWeight(.medium)
        }
        ScrollView {
          VStack(spacing: 8) {
            ForEach(allowed, id: \.self) { id in
              HStack {
                Text(names[id] ?? id)
                Spacer()
                Button("Remove") {
                  allowed.removeAll { $0 == id }
                  save()
                }
              }
            }
          }
        }
      }
      Spacer(minLength: 0)
    }.padding(.horizontal, 28).padding(.bottom, 15)
      .onAppear { refresh() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in refresh() }
  }

  func refresh() {
    ready = Insertion.shared.ready
    allowed = UserDefaults.standard.stringArray(forKey: PasteTargets.key) ?? []
    names = [:]
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      if let id = app.bundleIdentifier, id != Insertion.identifier {
        names[id] = app.localizedName ?? id
      }
    }
  }
  func save() { UserDefaults.standard.set(allowed, forKey: PasteTargets.key) }
  func openSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
  }
}
