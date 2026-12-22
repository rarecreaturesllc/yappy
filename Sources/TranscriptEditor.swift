import AVFoundation
import SwiftUI

// Take keyboard focus without activating yappy or changing the destination app.
@MainActor final class RecorderPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  var inputReady: () -> Bool = { Insertion.shared.ready }
  var connectReturn: (Session) -> Void = { ReturnKey.shared.start($0) }

  init(session: Session) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 414, height: 174),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    becomesKeyOnlyIfNeeded = true
    isReleasedWhenClosed = false
    animationBehavior = .none
    // The rounded recorder draws its own shadow inside the transparent panel.
    hasShadow = false
    isOpaque = false
    backgroundColor = .clear
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    hidesOnDeactivate = false
    contentView = NSHostingView(rootView: Overlay(session: session))
    session.endEditing = { [weak self] in self?.returnKeyboard() }
  }

  private func returnKeyboard() {
    guard isKeyWindow || firstResponder is DictationTextView else { return }
    if let editor = firstResponder as? DictationTextView {
      editor.commitMarkedText()
    }
    makeFirstResponder(nil)
    // Release the nonactivating panel's keyboard focus in place. Ordering
    // it out here made the next phase show the same window all over again.
    if isKeyWindow { NSApp.deactivate() }
    Insertion.shared.invalidateConnection()
  }
}

@MainActor final class DictationTextView: NSTextView {
  weak var session: Session?
  private var focusedForRecording = false
  private var attemptedReturn = false
  private var triedEarlyConnection = false
  private var handoff: Task<Void, Never>?
  private var replacedRange: NSRange?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    requestTypingFocus()
  }

  func requestTypingFocus() {
    guard let session, window is RecorderPanel else { return }
    if focusedForRecording {
      prepareReturnIfNeeded(session)
      return
    }
    // Wait for SwiftUI to attach the editor and order the panel. Never reclaim
    // focus after the user deliberately clicks away from this recording.
    DispatchQueue.main.async { [weak self, weak session] in
      guard let self, let session, self.session === session, !self.focusedForRecording,
        let panel = self.window as? RecorderPanel, panel.isVisible,
        session.phase == .listening || (session.phase == .preparing &&
          AVCaptureDevice.authorizationStatus(for: .audio) == .authorized),
        !session.returnPending, !session.returnArmed, Insertion.shared.recordingTargetIsCurrent
      else { return }
      if self.connectBeforeTyping(session, in: panel) { return }
      panel.makeKey()
      self.focusedForRecording = panel.makeFirstResponder(self) && panel.isKeyWindow
      if self.focusedForRecording { self.prepareReturnIfNeeded(session) }
    }
  }

  // Keep an eligible destination key from the start. Its input client can
  // then route letters to the draft and handle Return immediately after them.
  private func connectBeforeTyping(_ session: Session, in panel: RecorderPanel) -> Bool {
    guard session.accessibleTarget == nil, !triedEarlyConnection, !attemptedReturn, session.phase == .listening,
      !session.returnPending, !session.returnArmed, !session.hasEdits, string.isEmpty,
      !hasMarkedText(), ReturnKey.canPrepare, panel.inputReady(),
      Insertion.shared.recordingTargetIsCurrent else { return false }
    triedEarlyConnection = true
    focusedForRecording = false
    session.returnPending = true
    session.endEditing()
    if session.returnPending && session.phase == .listening { panel.connectReturn(session) }
    return session.returnPending || session.returnArmed
  }

  // If the blank field could not connect, keep the local editor through a
  // typing burst and retry once there is a draft.
  private func prepareReturnIfNeeded(_ session: Session) {
    guard session.accessibleTarget == nil else { return }
    if session.phase == .listening, !triedEarlyConnection, !session.hasDraftForReturn {
      // Leave SwiftUI's update pass before publishing the connection state.
      DispatchQueue.main.async { [weak self, weak session] in
        guard let self, let session, self.session === session,
          let panel = self.window as? RecorderPanel, panel.isKeyWindow, panel.firstResponder === self
        else { return }
        if !self.connectBeforeTyping(session, in: panel), !self.focusedForRecording {
          self.requestTypingFocus()
        }
      }
      return
    }
    guard session.phase == .listening, !attemptedReturn, !session.returnPending,
      !session.returnArmed, session.hasDraftForReturn, ReturnKey.canPrepare else { return }
    guard handoff == nil else { return }
    handoff = Task { @MainActor [weak self, weak session] in
      // Never move the keyboard in the middle of a typing burst.
      if session?.hasEdits == true { try? await Task.sleep(for: .milliseconds(500)) }
      guard !Task.isCancelled, let self, let session, self.session === session else { return }
      self.handoff = nil
      guard !self.attemptedReturn, session.phase == .listening, session.hasDraftForReturn,
        let panel = self.window as? RecorderPanel, panel.isKeyWindow, panel.firstResponder === self,
        !self.hasMarkedText(), self.selectedRange() == NSRange(location: self.string.utf16.count, length: 0),
        Insertion.shared.recordingTargetIsCurrent, ReturnKey.canPrepare, panel.inputReady()
      else { return }
      self.attemptedReturn = true
      self.focusedForRecording = false
      session.returnPending = true
      session.endEditing()
      guard self.session === session, session.phase == .listening, session.returnPending else { return }
      panel.connectReturn(session)
      self.requestTypingFocus()
    }
  }

  private let edits = UndoManager()
  override var undoManager: UndoManager? { edits }
  override var needsPanelToBecomeKey: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  // Decide on mouse-down so incoming speech cannot turn a drag into a selection.
  private var drag: RecorderDrag?

  override func mouseDown(with event: NSEvent) {
    if string.isEmpty, window is RecorderPanel {
      drag = RecorderDrag(event)
      return
    }
    guard session?.phase == .listening else { return }
    focusForEditing()
    super.mouseDown(with: event)
  }

  override func mouseDragged(with event: NSEvent) {
    guard drag != nil, let window else { return super.mouseDragged(with: event) }
    drag?.update(event, in: window)
  }

  override func mouseUp(with event: NSEvent) {
    guard let drag else { return super.mouseUp(with: event) }
    self.drag = nil
    if let window, !drag.finish(in: window), session?.phase == .listening {
      focusForEditing()
    }
  }

  private func focusForEditing() {
    handoff?.cancel()
    triedEarlyConnection = true
    if !string.isEmpty { attemptedReturn = true }
    focusedForRecording = true
    session?.accessibleTarget = nil
    ReturnKey.shared.stop()
    window?.makeKey()
    window?.makeFirstResponder(self)
  }

  override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool
  {
    guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    else { return false }
    // Invalidate before AppKit changes the text. SwiftUI can coalesce edits,
    // and unrelated preview updates must not restart the idle timer.
    handoff?.cancel()
    handoff = nil
    replacedRange = affectedCharRange
    return true
  }

  override func didChangeText() {
    let range = replacedRange
    replacedRange = nil
    super.didChangeText()
    if !hasMarkedText(), let session {
      session.editPreview(string, replacing: range)
      prepareReturnIfNeeded(session)
    }
  }

  func commitMarkedText() {
    guard hasMarkedText() else { return }
    unmarkText()
    session?.editPreview(string)
  }

  override func doCommand(by selector: Selector) {
    switch selector {
    case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
      if let event = NSApp.currentEvent, event.type == .keyDown,
        ReturnKey.isPlainReturn(event.keyCode, event.modifierFlags), !event.isARepeat {
        session?.completeWithReturn()
      } else {
        session?.complete()
      }
    case #selector(cancelOperation(_:)):
      session?.cancel()
    default: super.doCommand(by: selector)
    }
  }

  // A menu-bar app has no Edit menu to route the standard shortcuts.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
    let flags = event.modifierFlags.intersection([.command, .control, .shift, .option])
    if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
      edits.redo()
      return true
    }
    guard flags == .command else { return super.performKeyEquivalent(with: event) }
    switch event.charactersIgnoringModifiers {
    case "a": selectAll(nil)
    case "z": edits.undo()
    case "x": cut(nil)
    case "c": copy(nil)
    case "v": pasteAsPlainText(nil)
    default: return super.performKeyEquivalent(with: event)
    }
    return true
  }

  func show(_ value: String) {
    guard value != string, !hasMarkedText(), let storage = textStorage else { return }
    let selection = selectedRange()
    let editing = window?.isKeyWindow == true && window?.firstResponder === self
    let follow = !editing || (selection.length == 0 && selection.location == storage.length)
    // A recognition result isn't an undoable typing action. In particular it
    // must not remove the selection while somebody edits an earlier word.
    storage.setAttributedString(NSAttributedString(string: value, attributes: typingAttributes))
    let start = min(selection.location, storage.length)
    let range =
      follow
      ? NSRange(location: storage.length, length: 0)
      : NSRange(location: start, length: min(selection.length, storage.length - start))
    setSelectedRange(range)
    if follow { scrollRangeToVisible(range) }
  }
}

struct TranscriptEditor: NSViewRepresentable {
  @Environment(\.colorScheme) private var scheme
  let session: Session
  let text: String
  var compactHeight = false

  func makeNSView(context: Context) -> NSScrollView {
    let view = DictationTextView(frame: NSRect(x: 0, y: 0, width: 354, height: 23))
    view.session = session
    view.isRichText = false
    view.importsGraphics = false
    view.isEditable = true
    view.isSelectable = true
    view.allowsUndo = true
    view.usesFindPanel = false
    view.isAutomaticTextCompletionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.drawsBackground = false
    view.textContainerInset = NSSize(width: 0, height: 2)
    view.textContainer?.lineFragmentPadding = 0
    view.textContainer?.widthTracksTextView = true
    view.autoresizingMask = [.width]
    view.minSize = .zero
    view.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.isVerticallyResizable = true
    view.isHorizontallyResizable = false
    let font = NSFont.systemFont(ofSize: 15, weight: .medium)
    view.font = NSFont(
      descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: 15)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 2
    view.defaultParagraphStyle = paragraph
    view.setAccessibilityLabel("Live dictation")
    view.setAccessibilityHelp("Edit these words while recording. Return finishes dictation.")
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.hasVerticalScroller = false
    scroll.hasHorizontalScroller = false
    scroll.documentView = view
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? DictationTextView else { return }
    let color = NSColor(scheme.text)
    if view.textColor != color { view.textColor = color }
    view.insertionPointColor = NSColor(scheme.highlight)
    view.show(text)
    view.requestTypingFocus()
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context)
    -> CGSize?
  {
    guard let width = proposal.width, width.isFinite, width > 0,
      let view = scroll.documentView as? DictationTextView,
      let manager = view.layoutManager, let container = view.textContainer
    else { return nil }
    if view.frame.width != width {
      view.setFrameSize(NSSize(width: width, height: view.frame.height))
    }
    manager.ensureLayout(for: container)
    let height = ceil(manager.usedRect(for: container).height) + 4
    return CGSize(width: width, height: min(compactHeight ? 40 : 63, max(23, height)))
  }

  static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
    guard let view = scroll.documentView as? DictationTextView else { return }
    view.session = nil
    view.undoManager?.removeAllActions()
    view.string = ""
  }
}
