import SwiftUI

// Keep the pointer's display as the destination for each new recording.
// Fractions of the available travel also work after a resolution or Dock change.
struct RecorderPosition {
  let visible: CGRect
  let size: CGSize

  private var travelX: CGFloat { max(0, visible.width - size.width) }
  private var travelY: CGFloat { max(0, visible.height - size.height) }

  func clamp(_ point: CGPoint) -> CGPoint {
    CGPoint(
      x: min(max(point.x, visible.minX), visible.minX + travelX),
      y: min(max(point.y, visible.minY), visible.minY + travelY))
  }

  func origin(defaults: UserDefaults = .standard) -> CGPoint {
    let top = defaults.bool(forKey: "top")
    if let saved = defaults.array(forKey: "recorderPosition") as? [Double],
      saved.count == 3, saved[2] == (top ? 1 : 0)
    {
      return clamp(CGPoint(
        x: visible.minX + saved[0] * travelX, y: visible.minY + saved[1] * travelY))
    }
    return clamp(CGPoint(
      x: visible.midX - size.width / 2,
      y: top ? visible.maxY - size.height - 24 : visible.minY + 24))
  }

  func save(_ point: CGPoint, defaults: UserDefaults = .standard) {
    let point = clamp(point)
    let values: [Double] = [
      (point.x - visible.minX) / max(1, travelX),
      (point.y - visible.minY) / max(1, travelY),
      defaults.bool(forKey: "top") ? 1 : 0,
    ]
    defaults.set(values, forKey: "recorderPosition")
  }
}

@MainActor struct RecorderDrag {
  private let grab: CGPoint
  private var moved = false

  init(_ event: NSEvent) { grab = event.locationInWindow }

  mutating func update(_ event: NSEvent, in window: NSWindow) {
    let point = event.locationInWindow
    guard moved || hypot(point.x - grab.x, point.y - grab.y) >= 3 else { return }
    let mouse = window.convertPoint(toScreen: point)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
      ?? window.screen else { return }
    moved = true
    let position = RecorderPosition(visible: screen.visibleFrame, size: window.frame.size)
    window.setFrameOrigin(position.clamp(CGPoint(x: mouse.x - grab.x, y: mouse.y - grab.y)))
  }

  @discardableResult
  func finish(in window: NSWindow) -> Bool {
    guard moved, let screen = window.screen else { return false }
    RecorderPosition(visible: screen.visibleFrame, size: window.frame.size)
      .save(window.frame.origin)
    return true
  }
}

struct RecorderHandle: NSViewRepresentable {
  final class Handle: NSView {
    private var drag: RecorderDrag?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { drag = RecorderDrag(event) }

    override func mouseDragged(with event: NSEvent) {
      if let window { drag?.update(event, in: window) }
    }

    override func mouseUp(with event: NSEvent) {
      if let window { drag?.finish(in: window) }
      drag = nil
    }
  }

  func makeNSView(context: Context) -> Handle {
    let view = Handle()
    view.toolTip = "Drag to move the recorder."
    return view
  }

  func updateNSView(_ view: Handle, context: Context) {}
}
