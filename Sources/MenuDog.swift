import SwiftUI

// A single-color profile drawn at status-bar scale.
struct MenuDog: View {
  let frame: Int
  static let steps = 6

  var body: some View {
    Canvas { context, size in
      context.scaleBy(x: size.width / 22, y: size.height / 22)
      let opening = CGFloat(frame) / CGFloat(Self.steps)
      let jaw = 14 + opening * 4
      let style = StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
      let head = Path { p in
        p.move(to: CGPoint(x: 5.5, y: 13.5))
        p.addCurve(
          to: CGPoint(x: 13.8, y: 7.1),
          control1: CGPoint(x: 5, y: 2.5), control2: CGPoint(x: 11, y: 1.5))
        p.addLine(to: CGPoint(x: 19.8, y: 7.5))
        p.addQuadCurve(to: CGPoint(x: 16.5, y: 13.2), control: CGPoint(x: 20, y: 12.8))
        p.addQuadCurve(to: CGPoint(x: 11.3, y: 12.5), control: CGPoint(x: 13.4, y: 13.6))
        p.addQuadCurve(to: CGPoint(x: 16.4, y: jaw), control: CGPoint(x: 12.4, y: jaw))
        p.addCurve(
          to: CGPoint(x: 5.5, y: 13.5),
          control1: CGPoint(x: 14.8, y: jaw + 3.6), control2: CGPoint(x: 7.6, y: 19.5))
      }
      context.stroke(head, with: .color(.black), style: style)
      if opening >= 0.5 {
        let bark = Path { p in
          p.move(to: CGPoint(x: 18.4, y: 14.7))
          p.addLine(to: CGPoint(x: 21.2, y: 13.6))
          p.move(to: CGPoint(x: 18.4, y: 16.9))
          p.addLine(to: CGPoint(x: 21.2, y: 18))
        }
        context.stroke(bark, with: .color(.black), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
      }
      let ear = Path { p in
        p.move(to: CGPoint(x: 8, y: 4.2))
        p.addCurve(
          to: CGPoint(x: 1.3, y: 13.8),
          control1: CGPoint(x: 3.8, y: 2.9), control2: CGPoint(x: 0.1, y: 8))
        p.addCurve(
          to: CGPoint(x: 8, y: 4.2),
          control1: CGPoint(x: 2.6, y: 17.8), control2: CGPoint(x: 7.4, y: 14))
      }
      context.fill(ear, with: .color(.black))
      context.fill(
        Path(ellipseIn: CGRect(x: 9, y: 7.3, width: 2.1, height: 2.4)), with: .color(.black))
      context.fill(
        Path(ellipseIn: CGRect(x: 16.6, y: 6.6, width: 4.4, height: 3.7)), with: .color(.black))
    }.frame(width: 22, height: 22)
  }

  @MainActor static func icon(_ frame: Int) -> NSImage {
    let renderer = ImageRenderer(content: MenuDog(frame: frame))
    renderer.scale = 3
    let image = renderer.nsImage!
    image.isTemplate = true
    return image
  }
}

struct JawMotion {
  private(set) var frame = 0
  private var last = ContinuousClock.now

  mutating func update(level: Double, at now: ContinuousClock.Instant = .now) -> Bool {
    guard now - last >= .milliseconds(60) else { return false }
    last = now
    let target = Int((max(0, min(1, (level - 0.07) * 2.8)) * Double(MenuDog.steps)).rounded())
    let next = max(frame - 2, target)
    guard next != frame else { return false }
    frame = next
    return true
  }
}
