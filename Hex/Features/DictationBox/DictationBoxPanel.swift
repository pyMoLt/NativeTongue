import AppKit
import ComposableArchitecture
import HexCore
import SwiftUI

/// Floating or normal-layering typeable panel for the dictation box.
/// Recording leaves the target app focused; after transcription the editor
/// becomes the active typing target.
final class DictationBoxPanel: NSPanel {
  private var allowsMainWindow = false
  var onEscape: (() -> Void)?
  var onShortcut: ((NSEvent) -> Bool)?

  init(content: some View) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
      styleMask: [.titled, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    applyPinned(true)
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    standardWindowButton(.closeButton)?.isHidden = true
    standardWindowButton(.miniaturizeButton)?.isHidden = true
    standardWindowButton(.zoomButton)?.isHidden = true
    // The content's minimum size (style, scale, text size) limits resizing, so
    // controls are never cut off at the edges.
    minSize = NSSize(width: 300, height: 120)
    // Writing Tools may send text to Apple's servers, so the box does not offer them.
    let hosting = NSHostingView(rootView: content.writingToolsBehavior(.disabled))
    hosting.sizingOptions = [.minSize]
    // The title bar is hidden: no safe-area inset, so the content starts right
    // below the drag handle instead of under an empty 28 pt band.
    hosting.safeAreaRegions = []
    contentView = hosting
    title = "Dictation Box"
    setAccessibilityTitle("Dictation Box")
    if !setFrameUsingName("LocalASRDictationBox") {
      placeAboveDock()
    }
    setFrameAutosaveName("LocalASRDictationBox")
  }

  /// Switches live between Always-on-top (floating) and Normal window behaviour
  /// so users can research in other apps while keeping the box open behind them.
  func applyPinned(_ pinned: Bool) {
    allowsMainWindow = !pinned
    level = pinned ? .floating : .normal
    collectionBehavior = pinned
      ? [.fullScreenAuxiliary, .moveToActiveSpace]
      : [.managed, .moveToActiveSpace]
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { allowsMainWindow }

  override func cancelOperation(_ sender: Any?) {
    onEscape?()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if onShortcut?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }

  override func performClose(_ sender: Any?) {}

  /// Default position: bottom centre of the screen with the mouse, above the Dock.
  func placeAboveDock() {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    let size = frame.size
    setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24))
  }
}

/// Shows/hides the panel on the box notifications and forwards workspace focus updates.
@MainActor
final class DictationBoxPanelController {
  private var panel: DictationBoxPanel?
  private var observers: [NSObjectProtocol] = []

  private let store: StoreOf<AppFeature>

  private var look: DictationBoxAppearance { store.dictationBox.hexSettings.appearance.dictationBox }

  init(store: StoreOf<AppFeature>) {
    self.store = store
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .presentDictationBox, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.show(store: store) }
    })
    observers.append(center.addObserver(forName: .dismissDictationBox, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
    })
    observers.append(center.addObserver(forName: .focusDictationBox, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.focusEditor() }
    })
    observers.append(center.addObserver(forName: .resetDictationBoxPosition, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let panel = self.panel else { return }
        let size = DictationBoxMetrics.defaultSize(self.look.style)
        let scale = self.look.clampedScale
        panel.setContentSize(NSSize(width: size.width * scale, height: size.height * scale))
        panel.placeAboveDock()
      }
    })
    observers.append(center.addObserver(forName: .dictationBoxLookChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.updateOpacity()
        self?.updateWindowAppearance()
      }
    })
    observers.append(center.addObserver(forName: .dictationBoxPinChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.panel?.applyPinned(self.store.dictationBox.isPinned)
      }
    })
    observers.append(center.addObserver(forName: .dictationBoxExternalAppChanged, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.store.dictationBox.isPresented,
              let target = DictationTargetTracker.shared.latestExternalApp
        else { return }
        self.store.send(.dictationBox(.externalAppActivated(target)))
      }
    })
    observers.append(center.addObserver(forName: .tapePlaybackTick, object: nil, queue: .main) { [weak self] note in
      MainActor.assumeIsolated {
        guard let self, self.store.dictationBox.isPresented,
              let time = note.userInfo?["time"] as? Double
        else { return }
        self.store.send(.dictationBox(.tapePlaybackTick(time)))
      }
    })
    observers.append(center.addObserver(forName: .tapePlaybackFinished, object: nil, queue: .main) { [weak self] note in
      MainActor.assumeIsolated {
        guard let self, self.store.dictationBox.isPresented,
              let time = note.userInfo?["time"] as? Double
        else { return }
        self.store.send(.dictationBox(.tapePlaybackFinished(time)))
      }
    })
    // Less in the way while another app is active; opaque while you work in the box.
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
        MainActor.assumeIsolated {
          guard let self, let panel = self.panel, note.object as? NSWindow === panel else { return }
          self.updateOpacity()
        }
      })
    }
  }

  /// Own light/dark mode of the box (Appearance → Dictation Box → own look).
  private func updateWindowAppearance() {
    guard let panel else { return }
    let appearance = look.ownColorScheme?.boxWindowAppearance
    if panel.appearance?.name != appearance?.name { panel.appearance = appearance }
  }

  private func updateOpacity() {
    guard let panel else { return }
    let target = panel.isKeyWindow ? 1 : CGFloat(look.clampedInactiveOpacity)
    if panel.alphaValue != target { panel.animator().alphaValue = target }
  }

  private func show(store: StoreOf<AppFeature>) {
    if panel == nil {
      let created = DictationBoxPanel(content: DictationBoxView(
        store: store.scope(state: \.dictationBox, action: \.dictationBox),
        transcription: store.scope(state: \.transcription, action: \.transcription)
      ))
      created.onEscape = { [weak store] in
        store?.send(.dictationBox(.escapePressed))
      }
      created.onShortcut = { [weak store] event in
        guard let store else { return false }
        return Self.handlePanelShortcut(event: event, store: store)
      }
      panel = created
    }
    panel?.applyPinned(store.dictationBox.isPinned)
    updateWindowAppearance()
    panel?.orderFrontRegardless()
    updateOpacity()
  }

  /// Handles command-level box shortcuts regardless of which subview currently has focus.
  private static func handlePanelShortcut(event: NSEvent, store: StoreOf<AppFeature>) -> Bool {
    guard store.dictationBox.isPresented, store.dictationBox.phase == .editing else { return false }
    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let keyCode = event.keyCode
    let config = store.dictationBox.hexSettings.dictationBoxConfig

    // ⌘↩ confirm (when configured for commandReturn)
    if config.confirmKey == .commandReturn, flags == .command, (keyCode == 36 || keyCode == 76) {
      guard !store.dictationBox.isCommandMode else { return false }
      store.send(.dictationBox(.confirmTapped))
      return true
    }
    guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
    // ⌘⇧C copy to clipboard
    if flags == [.command, .shift], chars == "c" {
      store.send(.dictationBox(.copyTapped))
      return true
    }
    // ⌘⇧A run default AI style
    if flags == [.command, .shift], chars == "a" {
      guard store.dictationBox.offersAI || store.dictationBox.isCommandMode else { return false }
      let styleID = store.dictationBox.targetSettings.postProcessing.boxStyleID
      store.send(.dictationBox(.aiTapped(styleID)))
      return true
    }
    // ⌘T switch insert destination (Origin ↔ Frontmost)
    if flags == .command, chars == "t" {
      store.send(.dictationBox(.toggleDestination))
      return true
    }
    // ⌘P toggle pin (Always on top ↔ Normal window)
    if flags == .command, chars == "p" {
      store.send(.dictationBox(.togglePinned))
      return true
    }

    // Tape-style transport & editing shortcuts (active in Around-playhead mode,
    // or with Option modifier even while typing in Full-text mode).
    if store.dictationBox.isTapeStyle {
      let inPlayheadMode = store.dictationBox.tape.viewMode == .aroundPlayhead
      if inPlayheadMode || flags.contains(.option) {
        // Left / Right arrow: ±5 s (Shift: ±1 s, Command: Start / End)
        if keyCode == 123 { // Left arrow
          if flags.contains(.command) { store.send(.dictationBox(.tapeJumpStart)); return true }
          if flags.contains(.shift) { store.send(.dictationBox(.tapeStep(-1))); return true }
          if flags.isEmpty || flags == .option { store.send(.dictationBox(.tapeStep(-5))); return true }
        }
        if keyCode == 124 { // Right arrow
          if flags.contains(.command) { store.send(.dictationBox(.tapeJumpEnd)); return true }
          if flags.contains(.shift) { store.send(.dictationBox(.tapeStep(1))); return true }
          if flags.isEmpty || flags == .option { store.send(.dictationBox(.tapeStep(5))); return true }
        }
        // Space (or ⌥Space): Play / Pause
        if keyCode == 49, (inPlayheadMode && flags.isEmpty) || flags == .option {
          store.send(.dictationBox(.tapeTogglePlay))
          return true
        }
        // M (or ⌥M): Mute / Unmute
        if chars == "m", (inPlayheadMode && flags.isEmpty) || flags == .option {
          store.send(.dictationBox(.tapeToggleMute))
          return true
        }
      }
      if inPlayheadMode {
        // Backspace / Delete deletes active waveform selection
        if (keyCode == 51 || keyCode == 117), flags.isEmpty, store.dictationBox.tape.hasSelection {
          store.send(.dictationBox(.tapeDeleteSelection))
          return true
        }
        // ⌘Z / ⌘⇧Z undo / redo tape edits
        if flags == .command, chars == "z", store.dictationBox.tape.canUndo {
          store.send(.dictationBox(.tapeUndo))
          return true
        }
        if flags == [.command, .shift], chars == "z", store.dictationBox.tape.canRedo {
          store.send(.dictationBox(.tapeRedo))
          return true
        }
      }
    }
    return false
  }

  private func focusEditor() {
    guard let panel else { return }
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    if let editor = findEditor(in: panel.contentView) {
      panel.makeFirstResponder(editor)
    }
  }

  private func findEditor(in view: NSView?) -> BoxTextView? {
    guard let view else { return nil }
    if let editor = view as? BoxTextView { return editor }
    for child in view.subviews {
      if let editor = findEditor(in: child) { return editor }
    }
    return nil
  }
}
