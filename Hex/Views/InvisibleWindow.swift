import AppKit
import SwiftUI

extension Notification.Name {
  /// The recording indicator is about to appear; its panel moves to the screen with the mouse.
  static let transcriptionIndicatorWillAppear = Notification.Name("transcriptionIndicatorWillAppear")
}

/// Transparent, click-through panel for the recording indicator at the top centre of a screen.
///
/// Only as large as the indicator can get (not the whole screen), and placed on the screen with
/// the mouse when the indicator appears, so there is no global mouse monitor and nothing runs
/// while the mouse moves.
class InvisibleWindow: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  /// Room for the widest indicator (live text, large text size) plus its shadow.
  static let panelSize = NSSize(width: 760, height: 160)

  init() {
    let styleMask: NSWindow.StyleMask = [.fullSizeContentView, .borderless, .utilityWindow, .nonactivatingPanel]
    super.init(contentRect: NSRect(origin: .zero, size: Self.panelSize), styleMask: styleMask, backing: .buffered, defer: false)

    level = .statusBar
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    ignoresMouseEvents = true
    hidesOnDeactivate = false
    canHide = false
    collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .stationary, .ignoresCycle]

    moveToScreenWithMouse()

    NotificationCenter.default.addObserver(
      self, selector: #selector(placementNeeded), name: NSApplication.didChangeScreenParametersNotification, object: nil
    )
    NotificationCenter.default.addObserver(
      self, selector: #selector(placementNeeded), name: .transcriptionIndicatorWillAppear, object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  /// Top centre of the screen the mouse is on (the indicator keeps its distance from the top edge).
  static func frame(on screen: NSRect, size: NSSize = panelSize) -> NSRect {
    NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height)
  }

  private func moveToScreenWithMouse() {
    let mouse = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
    let target = Self.frame(on: screen.frame)
    if frame != target { setFrame(target, display: false) }
  }

  @objc private func placementNeeded(_: Notification) {
    moveToScreenWithMouse()
  }
}

extension InvisibleWindow: NSWindowDelegate {
  static func fromView<V: View>(_ view: V) -> InvisibleWindow {
    let window = InvisibleWindow()
    window.contentView = NSHostingView(rootView: view)
    window.delegate = window
    return window
  }
}
