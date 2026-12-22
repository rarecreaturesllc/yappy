import Combine
import SwiftUI

let ink = Color(red: 0.105, green: 0.085, blue: 0.17)
let lilac = Color(red: 0.75, green: 0.70, blue: 1)
let paper = Color(red: 0.985, green: 0.98, blue: 0.965)

enum Appearance: String, CaseIterable {
  case system, light, dark

  var icon: String {
    switch self {
    case .system: "circle.lefthalf.filled"
    case .light: "sun.max.fill"
    case .dark: "moon.fill"
    }
  }

  @MainActor func apply() {
    switch self {
    case .system: NSApp.appearance = nil
    case .light: NSApp.appearance = NSAppearance(named: .aqua)
    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
    }
  }
}

extension ColorScheme {
  var text: Color { self == .dark ? Color(red: 0.96, green: 0.95, blue: 1) : ink }
  var canvas: Color { self == .dark ? Color(red: 0.105, green: 0.098, blue: 0.145) : paper }
  var sidebar: Color {
    self == .dark
      ? Color(red: 0.077, green: 0.07, blue: 0.11) : Color(red: 0.94, green: 0.93, blue: 0.97)
  }
  var raised: Color { self == .dark ? Color(red: 0.26, green: 0.24, blue: 0.34) : .white }
  var wash: Color { lilac.opacity(self == .dark ? 0.12 : 0.32) }
  var detail: Color { text.opacity(self == .dark ? 0.76 : 0.73) }
  var hairline: Color { text.opacity(self == .dark ? 0.16 : 0.12) }
  var highlight: Color { self == .dark ? lilac : Color(red: 0.35, green: 0.23, blue: 0.69) }
  var critical: Color {
    self == .dark
      ? Color(red: 1, green: 0.56, blue: 0.57) : Color(red: 0.68, green: 0.10, blue: 0.19)
  }
  var accent: Color { self == .dark ? lilac : ink }
  var onAccent: Color { self == .dark ? ink : .white }
}

struct Pup: View {
  var body: some View {
    Canvas { ctx, size in
      ctx.scaleBy(x: size.width / 200, y: size.height / 200)
      func draw(_ color: Color?, _ weight: CGFloat = 6, _ make: (inout Path) -> Void) {
        let path = Path(make)
        if let color {
          ctx.fill(path, with: .color(color))
        }
        ctx.stroke(
          path, with: .color(ink),
          style: StrokeStyle(
            lineWidth: weight, lineCap: .round, lineJoin: .round))
      }
      draw(paper) { p in
        p.move(to: CGPoint(x: 48, y: 144))
        p.addCurve(
          to: CGPoint(x: 113, y: 44), control1: CGPoint(x: 20, y: 100),
          control2: CGPoint(x: 54, y: 26))
        p.addQuadCurve(to: CGPoint(x: 128, y: 62), control: CGPoint(x: 124, y: 49))
        p.addCurve(
          to: CGPoint(x: 158, y: 99), control1: CGPoint(x: 171, y: 42),
          control2: CGPoint(x: 182, y: 76))
        p.addQuadCurve(to: CGPoint(x: 99, y: 119), control: CGPoint(x: 139, y: 123))
        p.addQuadCurve(to: CGPoint(x: 143, y: 152), control: CGPoint(x: 105, y: 157))
        p.addCurve(
          to: CGPoint(x: 48, y: 144), control1: CGPoint(x: 133, y: 181),
          control2: CGPoint(x: 74, y: 184))
      }
      draw(ink) { p in
        p.move(to: CGPoint(x: 72, y: 53))
        p.addCurve(
          to: CGPoint(x: 17, y: 126), control1: CGPoint(x: 38, y: 43),
          control2: CGPoint(x: 5, y: 85))
        p.addCurve(
          to: CGPoint(x: 72, y: 53), control1: CGPoint(x: 30, y: 164),
          control2: CGPoint(x: 71, y: 124))
      }
      draw(ink, 3) { $0.addEllipse(in: CGRect(x: 144, y: 53, width: 29, height: 23)) }
      draw(nil, 6) { p in
        p.move(to: CGPoint(x: 91, y: 85))
        p.addQuadCurve(to: CGPoint(x: 112, y: 77), control: CGPoint(x: 94, y: 70))
      }
      for (x, y, a, b) in [(151, 121, 173, 111), (153, 134, 175, 140)] {
        draw(nil, 6) { p in
          p.move(to: CGPoint(x: x, y: y))
          p.addLine(to: CGPoint(x: a, y: b))
        }
      }
    }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
  }
}

struct Icon: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 210).fill(
        LinearGradient(
          colors: [Color(red: 0.87, green: 0.83, blue: 1), lilac], startPoint: .top,
          endPoint: .bottom))
      Pup().padding(33)
    }.frame(width: 890, height: 890).frame(width: 1024, height: 1024)
  }
}

struct Pressable: ButtonStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(!enabled ? 0.5 : (configuration.isPressed ? 0.68 : 1))
  }
}

struct SearchField: View {
  @Environment(\.colorScheme) private var scheme
  @Binding var query: String
  @FocusState.Binding var searching: Bool
  let title: LocalizedStringKey
  var count: String? = nil

  var body: some View {
    HStack(spacing: 7) {
      Button { searching = true } label: { Image(systemName: "magnifyingglass") }
        .keyboardShortcut("f", modifiers: .command).accessibilityLabel(title)
      TextField(title, text: $query).textFieldStyle(.plain).focused($searching)
        .onExitCommand {
          if query.isEmpty { searching = false } else { query = "" }
        }
      if !query.isEmpty {
        if let count {
          Text(count).font(.caption).monospacedDigit().foregroundStyle(scheme.detail)
        }
        Button {
          query = ""
          searching = true
        } label: { Image(systemName: "xmark.circle.fill") }
          .accessibilityLabel("Clear search")
      }
    }
    .buttonStyle(Pressable()).padding(.horizontal, 10).frame(height: 33)
    .background(scheme.raised, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(
        searching ? scheme.highlight : scheme.hairline, lineWidth: searching ? 2 : 1))
  }
}

private struct Cap: View {
  @Environment(\.colorScheme) private var scheme
  let key: String
  init(_ key: String) { self.key = key }

  var body: some View {
    Text(key).font(.system(size: 13, weight: .semibold, design: .rounded))
      .padding(.horizontal, 9).frame(minWidth: 29, minHeight: 25)
      .background {
        RoundedRectangle(cornerRadius: 7).fill(scheme.raised)
          .shadow(color: ink.opacity(0.17), radius: 0, y: 2)
      }
      .overlay(RoundedRectangle(cornerRadius: 7).stroke(scheme.hairline))
  }
}

private struct Banner: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: -2) {
      ZStack {
        HStack(spacing: 0) {
          wave
          Spacer(minLength: 162)
          wave.scaleEffect(x: -1)
        }
        Pup().frame(width: 144, height: 144)
          .background(Circle().fill(scheme == .dark ? lilac : .clear).padding(5))
      }
      Text("Yap away").font(.system(size: 35, weight: .black, design: .rounded)).tracking(-1.2)
        .accessibilityAddTraits(.isHeader)
    }
    .frame(maxWidth: .infinity).frame(height: 224)
    .background(
      LinearGradient(
        colors: scheme == .dark
          ? [Color(red: 0.31, green: 0.255, blue: 0.49), Color(red: 0.18, green: 0.15, blue: 0.30)]
          : [Color(red: 0.89, green: 0.86, blue: 1), lilac],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    )
  }

  private var wave: some View {
    let bars: [CGFloat] = [16, 31, 62, 37, 13, 23, 54, 87, 49, 29, 14, 9]
    return HStack(spacing: 6) {
      ForEach(bars.indices, id: \.self) { index in
        Capsule().fill(scheme == .dark ? lilac.opacity(0.39) : Color.white.opacity(0.60))
          .frame(width: 5, height: bars[index])
      }
    }.accessibilityHidden(true)
  }
}

struct Home: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var session: Session
  @AppStorage("hold") private var hold = false
  @AppStorage("adaptiveHold") private var auto = false
  @AppStorage(ReturnKey.setting) private var submitOnReturn = false
  @State private var shortcutRetried = false

  private var downloading: Bool { session.phase == .loading }
  private var listening: Bool { session.phase == .listening }
  private var setup: Bool { !session.prepared || !session.inputReady }

  var body: some View {
    VStack(spacing: 0) {
      Banner()
      VStack(spacing: 16) {
        Group {
          if setup {
            setupInstructions
          } else if !session.shortcut {
            shortcutConflict
          } else {
            shortcuts
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        Button(action: primaryAction) {
          primaryLabel
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(scheme.onAccent)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(scheme.accent, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(Pressable())
        .disabled(session.busy && !listening && !downloading)
        Label("On device  ·  US English  ·  No audio saved", systemImage: "lock.fill")
          .font(.system(size: 12, weight: .medium)).foregroundStyle(scheme.detail)
      }
      .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 25)
    }.foregroundStyle(scheme.text).background(scheme.canvas)
  }

  @ViewBuilder private var primaryLabel: some View {
    if downloading {
      Label("Cancel download", systemImage: "xmark.circle")
    } else if listening {
      Label("Finish dictation", systemImage: "checkmark")
    } else if !session.prepared {
      Label("Download Parakeet V3", systemImage: "arrow.down.circle")
    } else if !session.inputReady {
      Label("Set up text insertion", systemImage: "keyboard")
    } else {
      Label("Start dictation", systemImage: "mic.fill")
    }
  }

  private func primaryAction() {
    if downloading {
      session.cancel()
    } else if listening {
      session.toggle()
    } else if !session.prepared {
      session.prepareModel()
    } else if !session.inputReady {
      session.showInsertion()
    } else {
      session.toggle()
    }
  }

  private var setupInstructions: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("One-time setup").font(.system(size: 20, weight: .bold, design: .rounded))
      step(
        1, ready: session.prepared, title: "Download Parakeet V3",
        detail: session.prepared
          ? "Your speech model is ready."
          : "Get the speech model from Hugging Face to transcribe on this Mac."
      )
      if downloading {
        HStack {
          ProgressView(value: Double(session.progress), total: 100)
            .tint(scheme.highlight).accessibilityLabel("Model download")
          Text("\(session.progress)%").monospacedDigit()
        }
      } else {
        step(
          2, ready: session.inputReady, title: "Enable the yappy input source",
          detail: "Insert text at your cursor without using the clipboard.")
      }
    }
  }

  private func step(_ index: Int, ready: Bool, title: String, detail: String) -> some View {
    HStack(alignment: .top, spacing: 11) {
      Group {
        if ready { Image(systemName: "checkmark") } else { Text("\(index)") }
      }.font(.system(size: 13, weight: .bold, design: .rounded))
        .frame(width: 26, height: 26).background(scheme.wash, in: Circle())
        .accessibilityLabel(ready ? "Complete" : "Step \(index)")
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .semibold))
        Text(detail).foregroundStyle(scheme.detail).fixedSize(horizontal: false, vertical: true)
      }
    }.accessibilityElement(children: .combine)
  }

  private var shortcutConflict: some View {
    VStack(alignment: .leading, spacing: 13) {
      Label(
        shortcutRetried ? "Shortcut still unavailable" : "Shortcut unavailable",
        systemImage: "keyboard"
      )
      .font(.system(size: 17, weight: .bold, design: .rounded))
      Text(
        session.shortcutIssue
          ?? "Choose another shortcut or quit the app using \(session.binding.spokenName) and try again."
      )
      .lineSpacing(2).foregroundStyle(scheme.detail).fixedSize(horizontal: false, vertical: true)
      ShortcutPicker(session: session)
      Button {
        session.retryShortcut()
        shortcutRetried = !session.shortcut
      } label: {
        Label("Retry \(session.binding.spokenName)", systemImage: "arrow.clockwise").fontWeight(
          .semibold
        )
        .foregroundStyle(scheme.highlight).padding(.vertical, 4)
      }.buttonStyle(Pressable()).disabled(session.busy)
    }
  }

  private var shortcuts: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(
        submitOnReturn
          ? "A filled paper plane means Return can send."
          : "Click a text field, then use these shortcuts."
      )
      .font(.system(size: 14, weight: .medium)).foregroundStyle(scheme.detail)
      .padding(.bottom, 10)
      shortcut(
        auto ? "Press or hold to talk" : (hold ? "Hold to talk" : "Start talking"),
        symbol: "mic"
      ) {
        dictationKeys(expanded: true)
      }
      Divider()
      shortcut("Insert text", symbol: "character.cursor.ibeam") {
        if hold && !auto {
          Text("Release or").foregroundStyle(scheme.detail)
          Cap("Return ↩").help("Return or keypad Enter")
        } else {
          Cap("Return ↩").help("Return or keypad Enter")
          Text("or").foregroundStyle(scheme.detail)
          dictationKeys(expanded: false)
        }
      }
      Divider()
      shortcut("Discard", symbol: "xmark") { Cap("Esc") }
      if auto {
        Text("When you hold the shortcut, release it to insert.")
          .foregroundStyle(scheme.detail).padding(.top, 4)
      }
    }
  }

  private func dictationKeys(expanded: Bool) -> some View {
    let shortcut = session.binding
    return HStack(spacing: 6) {
      Cap(expanded && shortcut == .optionSpace ? "⌥ Option" : shortcut.modifiersLabel)
      Cap("Space")
    }
    .accessibilityElement(children: .ignore).accessibilityLabel(shortcut.spokenName)
    .help(shortcut.spokenName)
  }

  private func shortcut<Keys: View>(_ label: String, symbol: String, @ViewBuilder keys: () -> Keys)
    -> some View
  {
    HStack(spacing: 6) {
      Image(systemName: symbol).font(.system(size: 14, weight: .medium))
        .foregroundStyle(scheme.highlight).frame(width: 20).accessibilityHidden(true)
      Text(label).font(.system(size: 14, weight: .semibold))
      Spacer()
      keys()
    }.frame(height: 47).accessibilityElement(children: .combine)
  }
}

private struct Elapsed: View {
  @Environment(\.colorScheme) private var scheme
  let start: Date?

  var body: some View {
    if let start {
      TimelineView(.periodic(from: start, by: 1)) { time in
        elapsed(max(0, Int(time.date.timeIntervalSince(start))))
      }
    } else {
      elapsed(0)
    }
  }

  private func elapsed(_ seconds: Int) -> some View {
    let remaining = max(0, Capture.maximumSeconds - seconds)
    let ending = remaining <= 30
    let clock = String(format: "%d:%02d", seconds / 60, seconds % 60)
    return Text(ending ? "\(remaining)s left" : clock)
      .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
      .foregroundStyle(ending ? scheme.critical : scheme.text)
      .accessibilityLabel(ending ? "Recording ends in" : "Listening")
      .accessibilityValue(
        ending ? "\(remaining) seconds" : "\(seconds / 60) minutes, \(seconds % 60) seconds"
      )
      .help("Recording stops automatically after \(Capture.maximumSeconds / 60) minutes.")
  }
}

// Only this canvas observes the microphone. Updating the meter shouldn't lay out
// the transcript or rebuild the dashboard at audio callback frequency.
private struct Waveform: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var meter: Meter

  var body: some View {
    let levels = meter.levels
    let color = scheme.highlight
    Canvas { context, size in
      guard !levels.isEmpty else { return }
      let step = size.width / CGFloat(levels.count)
      let thickness = min(4, step * 0.58)
      var bars = Path()
      for (index, value) in levels.enumerated() {
        let height = thickness + (size.height - thickness) * min(1, max(value, 0))
        let rect = CGRect(
          x: (CGFloat(index) + 0.5) * step - thickness / 2,
          y: (size.height - height) / 2, width: thickness, height: height)
        bars.addRoundedRect(
          in: rect, cornerSize: CGSize(width: thickness / 2, height: thickness / 2))
      }
      context.fill(
        bars,
        with: .linearGradient(
          Gradient(colors: [color.opacity(0.50), color, color]),
          startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
    }
    .frame(height: 26).accessibilityHidden(true)
  }
}

// Keep the finish glyph legible while the microphone starts.
private struct RecorderFinishStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
  }
}

private struct RecorderBrand: View {
  var body: some View {
    HStack(spacing: 4) {
      Pup().frame(width: 28, height: 28).background(lilac, in: Circle())
      Text("yappy").font(.system(size: 16, weight: .black, design: .rounded)).tracking(-0.5)
    }.fixedSize()
  }
}

struct Overlay: View {
  @Environment(\.colorScheme) private var scheme
  @AppStorage("compact") private var compact = false
  @AppStorage(ReturnKey.setting) private var submitOnReturn = false
  @AppStorage("top") private var top = false
  @ObservedObject var session: Session

  var interactive = true
  @State private var hovering = false
  @State private var destination: Insertion.ManualTarget?
  private var liveText: Bool { !compact && !session.preview.isEmpty }

  var body: some View {
    Group {
      switch session.phase {
      case .preparing, .listening, .finishing: recording
      case .retry: retry
      case .error: error
      case .ready, .loading:
        // The panel stays hosted between dictations. Keep it idle while hidden.
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
      }
    }
    .font(.system(size: 14, weight: .semibold, design: .rounded))
    .buttonStyle(Pressable()).foregroundStyle(scheme.text)
    .background(
      RoundedRectangle(cornerRadius: 24)
        .fill(scheme == .dark ? Color(red: 0.17, green: 0.16, blue: 0.23) : scheme.canvas)
        .shadow(color: scheme == .dark ? .black.opacity(0.16) : ink.opacity(0.12), radius: 4, y: 1)
    )
    .overlay {
      if scheme == .dark { RoundedRectangle(cornerRadius: 24).strokeBorder(scheme.hairline) }
    }
    .padding(.vertical, 9)
    .frame(width: 414, height: 174, alignment: top ? .top : .bottom)
  }

  private var showingCorrection: Bool {
    session.phase == .listening && (session.correction != nil || session.correctionMessage != nil)
  }

  @ViewBuilder private var correctionRow: some View {
    if let pair = session.correction {
      let mapping = "\(pair.original) → \(pair.replacement)"
      Button {
        session.remember(pair)
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "book.closed")
          Text("Remember").fixedSize()
          Text(mapping).truncationMode(.middle).foregroundStyle(scheme.text)
        }
        .padding(.horizontal, 9).frame(height: 23)
        .foregroundStyle(scheme.highlight).background(scheme.wash, in: Capsule())
        .contentShape(Capsule())
      }
      .help("Remember correction in Dictionary: " + mapping)
      .accessibilityLabel("Remember correction: replace \(pair.original) with \(pair.replacement)")
    } else if let message = session.correctionMessage {
      Text(message).foregroundStyle(scheme.detail).help(message).frame(height: 23)
    }
  }

  private var recording: some View {
    let showEditor = (interactive && !compact) || liveText || session.hasEdits
    let expanded = showEditor || session.keysUnavailable
    return VStack(spacing: expanded ? 8 : 0) {
      if top { controls }
      if expanded || interactive {
        VStack(alignment: .leading, spacing: 5) {
          if showEditor || interactive {
            if interactive {
              TranscriptEditor(session: session, text: session.preview, compactHeight: showingCorrection && session.keysUnavailable)
                .allowsHitTesting(session.phase != .finishing)
                .frame(maxWidth: .infinity)
                .background(
                  RoundedRectangle(cornerRadius: 7).fill(hovering ? scheme.wash : .clear)
                    .padding(-3)
                )
                .onHover { hovering = $0 }
                .overlay(alignment: .leading) {
                  if session.preview.isEmpty && showEditor {
                    Text("Speak or type…").foregroundStyle(scheme.detail)
                      .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                  }
                }
                .help("Type here while you speak. Return finishes dictation.")
            } else {
              transcript(follow: true)
            }
          }
          if showingCorrection {
            correctionRow.font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1)
          }
          if session.keysUnavailable {
            Text("Some shortcuts are unavailable. Use the buttons.")
              .font(.system(size: 12, weight: .medium)).foregroundStyle(scheme.detail)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(top ? .bottom : .top, 6)
        .frame(height: expanded ? nil : 0).clipped()
      }
      if !top { controls }
    }
    .padding(8).frame(width: expanded ? 390 : 326)
    .background { if interactive { RecorderHandle() } }
  }

  private var controls: some View {
    let listening = session.phase == .listening
    let finishing = session.phase == .finishing
    return HStack(spacing: 9) {
      dismiss(listening ? "Discard recording" : "Cancel")
      HStack(spacing: 9) {
        RecorderBrand()
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(listening || finishing ? "yappy" : "yappy, waiting for microphone")
        if finishing && session.queued {
          Text("Next queued").frame(maxWidth: .infinity)
        } else {
          Waveform(meter: session.meter)
        }
        if submitOnReturn || session.returnPending || session.canSubmit {
          Image(systemName: session.canSubmit ? "paperplane.fill" : "paperplane")
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 20, height: 24).fixedSize().foregroundStyle(scheme.highlight)
            .contentTransition(.identity)
            .accessibilityLabel(session.canSubmit ? "Submit on Return" :
              (session.returnPending ? "Connecting for Return" : "Return only inserts"))
            .help(
              session.canSubmit
                ? "Return also performs the field’s normal action. The checkmark only inserts."
                : "Return only inserts until the plane fills in.")
        }
        HStack(spacing: 5) {
          Circle().fill(listening || finishing ? scheme.critical : scheme.detail.opacity(0.5))
            .frame(width: 7, height: 7)
          Elapsed(start: listening || finishing ? session.startedAt : nil)
        }.fixedSize().accessibilityElement(children: .combine).accessibilityHidden(!listening)
      }
      .frame(height: 32)
      .overlay { if interactive { RecorderHandle() } }
      Button {
        if session.phase == .listening { session.complete() }
      } label: {
        Image(systemName: finishing ? "circle.dotted" : "checkmark")
          .symbolEffect(.rotate, options: .repeating, isActive: finishing)
          .font(.system(size: 15, weight: .bold)).foregroundStyle(scheme.onAccent)
          .frame(width: 32, height: 32).background(scheme.accent, in: Circle())
          .contentShape(Circle())
      }.help(finishing ? "Finishing…" : "Finish and insert").accessibilityLabel(finishing ? "Finishing…" : "Finish and insert")
        .buttonStyle(RecorderFinishStyle()).disabled(!listening).fixedSize()
    }
  }

  private func transcript(follow: Bool) -> some View {
    let text = Text(session.preview)
      .font(.system(size: 15, weight: .medium)).lineSpacing(2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
    return ViewThatFits(in: .vertical) {
      text
      ScrollView {
        text.padding(.trailing, 8)
      }
      .defaultScrollAnchor(follow ? .bottom : .top)
      .mask(
        LinearGradient(
          stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.13)],
          startPoint: follow ? .top : .bottom, endPoint: follow ? .bottom : .top)
      )
    }.frame(maxHeight: follow ? 63 : 42).fixedSize(horizontal: false, vertical: true)
  }

  private func refreshDestination() {
    guard interactive else { return }
    destination = Insertion.ManualTarget.snapshot(NSWorkspace.shared.frontmostApplication)
  }

  private var retry: some View {
    let displayed = destination
    return VStack(alignment: .leading, spacing: 7) {
      if session.inputReady {
        Text(displayed.map { "Insert into " + $0.name } ?? "Choose an app and click a text field.")
          .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
          .padding(.horizontal, 8)
      }
      HStack(spacing: 9) {
        VStack(spacing: 2) {
          ForEach(0..<3, id: \.self) { _ in
            HStack(spacing: 2) {
              Circle().frame(width: 3, height: 3)
              Circle().frame(width: 3, height: 3)
            }
          }
        }.foregroundStyle(scheme.detail).accessibilityHidden(true)
        transcript(follow: false)
      }
      .padding(.horizontal, 8).contentShape(Rectangle())
      .onDrag { NSItemProvider(object: session.preview as NSString) }
      .help("Drag your words into a text field.")
      Divider()
      HStack(spacing: 9) {
        Text(session.inputReady ? session.notice : "Enable yappy to insert this text.")
          .foregroundStyle(scheme.detail)
          .font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
          .padding(.leading, 6)
        Spacer(minLength: 0)
        if session.retryTitle == "Retry" {
          Button("Copy") { session.copyTranscript() }
            .fixedSize().help("Copy transcript to paste with ⌘V")
        }
        if session.inputReady {
          action(session.retryTitle) {
            session.retryInsertion(in: displayed)
            refreshDestination()
          }.id(displayed).disabled(displayed == nil)
        } else {
          action("Set up", perform: session.showInsertion)
        }
        dismiss("Dismiss transcript")
      }
    }.padding(.top, 13).padding(.horizontal, 11).padding(.bottom, 10).frame(width: 390)
      .onAppear { refreshDestination() }
      .onDisappear { destination = nil }
      .onReceive(NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didActivateApplicationNotification
      )) { _ in refreshDestination() }
  }

  private var error: some View {
    VStack(spacing: 10) {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: "exclamationmark.circle.fill")
          .font(.system(size: 17)).foregroundStyle(scheme.critical).padding(.top, 6)
        let message = Text(session.notice).font(.system(size: 14, weight: .medium))
          .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        ViewThatFits(in: .vertical) {
          message
          ScrollView { message }
        }.frame(maxHeight: 78).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        dismiss("Dismiss")
      }
      if let label = session.recoveryAction {
        action(label, perform: session.resolveError)
      }
    }
    .padding(.leading, 16).padding(.trailing, 11).padding(.vertical, 12)
    .frame(width: 390)
  }

  private func dismiss(_ label: String) -> some View {
    Button {
      session.cancel()
    } label: {
      Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
        .frame(width: 32, height: 32).background(scheme.text.opacity(0.08), in: Circle())
        .contentShape(Circle())
    }.help(label).accessibilityLabel(label)
  }

  private func action(_ title: String, perform: @escaping () -> Void) -> some View {
    Button(action: perform) {
      Text(title).foregroundStyle(scheme.onAccent).padding(.horizontal, 14)
        .frame(height: 32).background(scheme.accent, in: Capsule()).contentShape(Capsule())
    }.fixedSize()
  }
}
