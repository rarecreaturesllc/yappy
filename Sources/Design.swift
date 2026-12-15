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
  var accent: Color { self == .dark ? lilac : ink }
  var onAccent: Color { self == .dark ? ink : .white }
}

struct Pup: View {
  var template = false
  var body: some View {
    Canvas { ctx, size in
      ctx.scaleBy(x: size.width / 200, y: size.height / 200)
      func draw(_ color: Color?, _ weight: CGFloat = 6, _ make: (inout Path) -> Void) {
        let path = Path(make)
        if let color {
          if template && color != ink { ctx.blendMode = .destinationOut }
          ctx.fill(path, with: .color(template ? .black : color))
          ctx.blendMode = .normal
        }
        ctx.stroke(
          path, with: .color(ink),
          style: StrokeStyle(
            lineWidth: template ? weight + 3 : weight, lineCap: .round, lineJoin: .round))
      }
      // Open jaw, tongue, and muzzle
      draw(ink) { p in
        p.move(to: CGPoint(x: 66, y: 108))
        p.addQuadCurve(to: CGPoint(x: 143, y: 95), control: CGPoint(x: 100, y: 92))
        p.addQuadCurve(to: CGPoint(x: 109, y: 159), control: CGPoint(x: 156, y: 146))
        p.closeSubpath()
      }
      draw(Color(red: 1, green: 0.46, blue: 0.42), 5) { p in
        p.move(to: CGPoint(x: 107, y: 132))
        p.addCurve(
          to: CGPoint(x: 157, y: 133), control1: CGPoint(x: 132, y: 115),
          control2: CGPoint(x: 162, y: 99))
        p.addQuadCurve(to: CGPoint(x: 118, y: 156), control: CGPoint(x: 151, y: 151))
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
      for (x, y, a, b) in [(129, 36, 134, 19), (148, 39, 162, 25), (168, 44, 184, 40)] {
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

struct Cap: View {
  @Environment(\.colorScheme) private var scheme
  let key: String
  init(_ key: String) { self.key = key }
  var body: some View {
    Text(key).font(.system(size: 13, weight: .semibold, design: .rounded))
      .padding(.horizontal, 9).frame(height: 26)
      .background(scheme.raised, in: RoundedRectangle(cornerRadius: 7))
      .overlay(RoundedRectangle(cornerRadius: 7).stroke(scheme.text.opacity(0.13)))
      .shadow(color: ink.opacity(0.17), radius: 0, y: 2)
  }
}

struct Home: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var session: Session
  @AppStorage("hold") var hold = false
  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        LinearGradient(
          colors: scheme == .dark
            ? [
              Color(red: 0.31, green: 0.255, blue: 0.49), Color(red: 0.18, green: 0.15, blue: 0.30),
            ]
            : [Color(red: 0.88, green: 0.85, blue: 1), lilac], startPoint: .topLeading,
          endPoint: .bottomTrailing)
        HStack(spacing: 6) {
          ForEach(0..<45, id: \.self) { i in
            let height = 7 + abs(sin(Double(i) * 0.81)) * (i % 3 == 0 ? 80 : 45)
            Capsule().fill(scheme == .dark ? lilac.opacity(0.35) : Color.white.opacity(0.51)).frame(
              width: 5, height: abs(i - 22) < 8 ? 0 : height)
          }
        }.accessibilityHidden(true)
        VStack(spacing: -13) {
          Pup().frame(width: 154, height: 154).background(
            Circle().fill(scheme == .dark ? lilac : .clear).padding(5))
          Text("yappy").font(.system(size: 58, weight: .black, design: .rounded)).tracking(-3)
        }.padding(.top, 6)
      }.frame(height: 232).clipped()
      VStack(spacing: 19) {
        Text("Yap away").font(
          .system(size: 21, weight: .bold, design: .rounded))
        HStack(spacing: 6) {
          Cap("⌥ Option")
          Cap("Space")
          Spacer()
          Text(hold ? "Hold to talk" : "Tap to start and stop").foregroundStyle(
            scheme.text.opacity(0.76))
        }
        Divider()
        VStack(spacing: 6) {
          if !session.prepared {
            Text("One-time setup").fontWeight(.semibold)
            Text("Download Parakeet V3 from Hugging Face for on-device transcription.")
              .multilineTextAlignment(.center)
          } else {
            Text(
              hold
                ? "Release to finish or press Return." : "Press Return or Option–Space to finish."
            ).fontWeight(.semibold)
            Text("Escape discards your recording.")
          }
        }.foregroundStyle(scheme.text.opacity(0.78))
        if !session.shortcut {
          Text(
            "Option–Space is in use. Free the shortcut and reopen yappy, or use the menu bar."
          ).fixedSize(horizontal: false, vertical: true)
        }
        Button {
          if session.phase == .loading {
            session.cancel()
          } else if session.prepared {
            session.toggle()
          } else {
            session.prepareModel()
          }
        } label: {
          Label(
            session.phase == .loading
              ? "Cancel download · \(session.progress)%"
              : !session.prepared
                ? "Download Parakeet V3"
                : session.phase == .listening ? "Finish dictation" : "Start dictation",
            systemImage: session.phase == .loading
              ? "xmark.circle"
              : !session.prepared
                ? "arrow.down.circle" : session.phase == .listening ? "stop.fill" : "mic.fill"
          )
          .font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(scheme.onAccent)
          .frame(maxWidth: .infinity).frame(height: 46)
          .background(scheme.accent, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).disabled(
          session.busy && session.phase != .listening && session.phase != .loading)
        Label("On device  ·  US English  ·  No audio stored", systemImage: "lock.fill")
          .font(.callout).foregroundStyle(scheme.text.opacity(0.7))
      }.padding(28)
    }.frame(width: 430, height: 590, alignment: .top).foregroundStyle(scheme.text).background(
      scheme.canvas)
  }
}

struct Overlay: View {
  private var highlight: Color {
    scheme == .dark ? lilac : Color(red: 0.38, green: 0.26, blue: 0.74)
  }
  @Environment(\.colorScheme) private var scheme
  @AppStorage("compact") var compact = false
  @ObservedObject var session: Session
  var body: some View {
    VStack(spacing: 12) {
      if session.keysUnavailable && session.phase == .listening {
        Text("Shortcut unavailable · use the buttons").font(.caption)
      }
      if !compact && session.phase == .listening && !session.preview.isEmpty {
        Text(session.preview).lineLimit(3).truncationMode(.head).frame(
          maxWidth: .infinity, alignment: .leading
        )
        .font(.system(size: 16, weight: .medium)).padding(.horizontal, 5)
      }
      HStack(spacing: 12) {
        switch session.phase {
        case .listening:
          Button {
            session.cancel()
          } label: {
            Image(systemName: "xmark.circle.fill").font(.title)
          }.help("Discard").accessibilityLabel("Discard")
          HStack(spacing: 3) {
            ForEach(0..<28, id: \.self) { i in
              Capsule().fill(highlight).frame(width: 4, height: 4 + session.levels[i] * 27)
            }
          }.frame(height: 32).accessibilityLabel("Listening")
          Button {
            session.toggle()
          } label: {
            Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(highlight)
          }.help("Finish dictation").accessibilityLabel("Finish dictation")
        case .retry:
          VStack(alignment: .leading, spacing: 10) {
            ScrollView {
              Text(session.preview).font(.system(size: 15)).frame(
                maxWidth: .infinity, alignment: .leading
              ).fixedSize(horizontal: false, vertical: true)
            }.frame(height: 72)
            HStack {
              Text(session.notice).font(.callout)
              Spacer()
              Button("Retry") { session.retryInsertion() }.foregroundStyle(highlight)
              Button {
                session.cancel()
              } label: {
                Image(systemName: "xmark")
              }.accessibilityLabel("Dismiss transcript")
            }
          }
        case .inserted:
          Image(systemName: "checkmark.circle.fill").foregroundStyle(highlight)
          Text(
            session.notice
          )
        case .error:
          Text(session.notice).lineLimit(4).fixedSize(horizontal: false, vertical: true)
          Button {
            session.cancel()
          } label: {
            Image(systemName: "xmark")
          }.accessibilityLabel("Dismiss")
        default:
          ProgressView().controlSize(.small)
          Text(session.phase == .preparing ? "Getting ready…" : "Finishing…")
          Button {
            session.cancel()
          } label: {
            Image(systemName: "xmark")
          }.accessibilityLabel("Cancel")
        }
      }.font(.system(size: 14, weight: .semibold, design: .rounded))
    }.buttonStyle(.plain).foregroundStyle(scheme.text).padding(17).frame(maxWidth: 390)
      .background(
        scheme == .dark ? scheme.raised : scheme.canvas, in: RoundedRectangle(cornerRadius: 27)
      )
      .overlay(RoundedRectangle(cornerRadius: 27).stroke(scheme.text.opacity(0.17)))
      .fixedSize(
        horizontal: (compact || session.preview.isEmpty) && session.phase != .error
          && session.phase != .retry, vertical: true
      )
      .frame(width: 414, height: 174, alignment: .bottom)
  }
}
