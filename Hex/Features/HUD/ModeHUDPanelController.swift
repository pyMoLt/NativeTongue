import AppKit
import HexCore
import SwiftUI

/// Content displayed in the brief, non-activating glass HUD pill.
struct ModeHUDPayload: Equatable, Sendable {
  let symbol: String
  let title: String
  let detail: String?

  static func mode(_ mode: DictationMode, modelName: String?) -> Self {
    let symbol: String = switch mode {
    case .normal: "waveform"
    case .literal: "text.quote"
    case .streaming: "dot.radiowaves.left.and.right"
    }
    return ModeHUDPayload(symbol: symbol, title: mode.shortName, detail: modelName)
  }

  static let copied = ModeHUDPayload(symbol: "checkmark", title: "Copied", detail: nil)
}

/// Understated, macOS-native glass capsule for shortcut feedback (mode switches, copy).
struct ModeHUDView: View {
  let payload: ModeHUDPayload
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: payload.symbol)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary.opacity(0.85))
      Text(payload.title.uiLocalized)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary)
      if let detail = payload.detail, !detail.isEmpty {
        Rectangle()
          .fill(Color.primary.opacity(0.16))
          .frame(width: 1, height: 12)
        Text(detail.uiLocalized)
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background {
      if theme.glass == .solid {
        Capsule()
          .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.98))
      } else {
        Capsule()
          .fill(.ultraThinMaterial)
      }
    }
    .overlay {
      Capsule()
        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11), lineWidth: 0.5)
    }
    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 14, y: 6)
    .fixedSize()
  }
}

/// Manages a single reusable, click-through glass HUD panel.
/// Zero background timers exist while the HUD is hidden.
@MainActor
final class ModeHUDPanelController {
  private var panel: NSPanel?
  private var hideTask: Task<Void, Never>?
  private var observer: NSObjectProtocol?
  private let appearanceProvider: () -> AppearanceSettings

  init(appearanceProvider: @escaping () -> AppearanceSettings) {
    self.appearanceProvider = appearanceProvider
    observer = NotificationCenter.default.addObserver(
      forName: .showModeHUD,
      object: nil,
      queue: .main
    ) { [weak self] note in
      guard let payload = note.userInfo?["payload"] as? ModeHUDPayload else { return }
      MainActor.assumeIsolated { self?.show(payload) }
    }
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    hideTask?.cancel()
  }

  func show(_ payload: ModeHUDPayload) {
    hideTask?.cancel()

    let appearance = appearanceProvider()
    let view = ModeHUDView(payload: payload)
      .padding(20) // room for the soft drop shadow without clipping
      .flowThemed(appearance)
    let hosting = NSHostingView(rootView: view)
    let fitting = hosting.fittingSize

    let panel = ensurePanel()
    panel.appearance = resolvedAppearance(for: appearance.colorScheme)
    panel.contentView = hosting
    panel.setContentSize(fitting)
    positionBottomCenter(panel, size: fitting)

    if !panel.isVisible {
      panel.alphaValue = 0
      panel.orderFrontRegardless()
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = appearance.motion == .reduced ? 0 : 0.14
      panel.animator().alphaValue = 1
    }

    hideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(1_050))
      guard !Task.isCancelled, let self, let current = self.panel else { return }
      let duration: TimeInterval = self.appearanceProvider().motion == .reduced ? 0 : 0.22
      NSAnimationContext.runAnimationGroup { context in
        context.duration = duration
        current.animator().alphaValue = 0
      } completionHandler: { [weak current] in
        Task { @MainActor in
          guard let current, current.alphaValue <= 0.01 else { return }
          current.orderOut(nil)
        }
      }
    }
  }

  private func ensurePanel() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .statusBar
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    self.panel = panel
    return panel
  }

  private func positionBottomCenter(_ panel: NSPanel, size: NSSize) {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    let origin = NSPoint(
      x: round(visible.midX - size.width / 2),
      y: round(visible.minY + 34)
    )
    panel.setFrameOrigin(origin)
  }

  private func resolvedAppearance(for scheme: AppearanceColorScheme) -> NSAppearance? {
    switch scheme {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}
