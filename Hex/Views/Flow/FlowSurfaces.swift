import HexCore
import SwiftUI

// MARK: - Colour field

/// Soft mesh-gradient colour field behind a whole window. Each `variant`
/// (page) moves the colour points a little; changing it lets the colours flow
/// into the new arrangement. Nothing animates while the variant stays the
/// same, so an open window costs no energy at rest.
struct FlowBackdrop: View {
  var variant: Int = 0
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    let base = dark ? Color(red: 0.085, green: 0.088, blue: 0.105) : Color(red: 0.962, green: 0.964, blue: 0.976)
    let strength: Double = switch theme.background {
    case .vivid: dark ? 0.28 : 0.22
    case .subtle: dark ? 0.15 : 0.12
    case .off: 0
    }
    let layout = Self.layouts[abs(variant) % Self.layouts.count]
    let a = base.mix(with: theme.accent, by: strength)
    let b = base.mix(with: theme.companion, by: strength)
    let soft = base.mix(with: theme.accent, by: strength * 0.45)
    let colors: [Color] = layout.colors.map { slot in
      switch slot {
      case 0: base
      case 1: a
      case 2: b
      default: soft
      }
    }
    MeshGradient(width: 3, height: 3, points: layout.points, colors: colors, background: base)
      .background(base)
      .ignoresSafeArea()
      .animation(theme.animation(.smooth(duration: 1.1)), value: variant)
      .animation(theme.animation(.smooth(duration: 0.6)), value: theme)
      .accessibilityHidden(true)
  }

  private struct Layout {
    let points: [SIMD2<Float>]
    /// 0 = base, 1 = accent, 2 = companion, 3 = soft accent
    let colors: [Int]
  }

  private static let layouts: [Layout] = [
    Layout(points: [[0, 0], [0.55, 0], [1, 0], [0, 0.45], [0.40, 0.55], [1, 0.38], [0, 1], [0.62, 1], [1, 1]],
           colors: [1, 0, 2, 0, 3, 0, 2, 0, 1]),
    Layout(points: [[0, 0], [0.40, 0], [1, 0], [0, 0.60], [0.62, 0.42], [1, 0.55], [0, 1], [0.38, 1], [1, 1]],
           colors: [0, 2, 1, 3, 0, 0, 1, 0, 2]),
    Layout(points: [[0, 0], [0.60, 0], [1, 0], [0, 0.35], [0.50, 0.65], [1, 0.50], [0, 1], [0.55, 1], [1, 1]],
           colors: [2, 0, 0, 1, 0, 3, 0, 2, 1]),
    Layout(points: [[0, 0], [0.50, 0], [1, 0], [0, 0.52], [0.35, 0.40], [1, 0.62], [0, 1], [0.70, 1], [1, 1]],
           colors: [0, 1, 2, 0, 3, 0, 2, 1, 0]),
  ]
}

// MARK: - Glass surfaces

private struct FlowSurface<S: InsettableShape>: ViewModifier {
  let shape: S
  var interactive = false
  var highlighted = false
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast

  func body(content: Content) -> some View {
    let dark = scheme == .dark
    let tint = highlighted ? theme.accent.opacity(dark ? 0.20 : 0.13) : nil
    let outline = contrast == .increased
      ? Color.primary.opacity(0.35)
      : Color.primary.opacity(dark ? 0.10 : 0.08)
    let highlightedOutline = highlighted ? theme.accent.opacity(dark ? 0.45 : 0.38) : outline
    switch theme.glass {
    case .clear:
      content
        .glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
        .overlay(shape.strokeBorder(highlightedOutline, lineWidth: highlighted ? 1 : 0.5))
    case .frosted:
      content
        .background((dark ? Color.white.opacity(0.055) : Color.white.opacity(0.62)), in: shape)
        .glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
        .overlay(shape.strokeBorder(highlightedOutline, lineWidth: highlighted ? 1 : 0.5))
    case .solid:
      content
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .background(tint ?? .clear, in: shape)
        .overlay(shape.strokeBorder(highlightedOutline, lineWidth: highlighted ? 1 : 0.5))
    }
  }
}

extension View {
  /// The one surface of the Flow design: glass, frosted glass or solid,
  /// as chosen under Appearance.
  func flowSurface<S: InsettableShape>(_ shape: S, interactive: Bool = false, highlighted: Bool = false) -> some View {
    modifier(FlowSurface(shape: shape, interactive: interactive, highlighted: highlighted))
  }

  /// Card surface for grouped settings rows and model cards.
  func flowCard(highlighted: Bool = false) -> some View {
    flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.cardRadius, style: .continuous), highlighted: highlighted)
  }

  /// Rounded surface for single-row fields and standalone rows.
  func flowPill(highlighted: Bool = false) -> some View {
    flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.pillRadius, style: .continuous), highlighted: highlighted)
  }

  /// Large surface for lists, editors and tables.
  func flowPanel() -> some View {
    flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.panelRadius, style: .continuous))
  }
}

enum FlowMetrics {
  static let cardRadius: CGFloat = 14
  static let pillRadius: CGFloat = 14
  static let panelRadius: CGFloat = 16
  static let sidebarRadius: CGFloat = 22
  static let contentWidth: CGFloat = 680
  static let pagePadding: CGFloat = 28
  static let groupSpacing: CGFloat = 22
  static let pillSpacing: CGFloat = 8
  static let rowMinHeight: CGFloat = 44
  static let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 14)
  static let controlWidth: CGFloat = 252
  /// Narrowest a picker, segmented control or slider gets in a tight row (labels shorten first).
  static let controlMinimumWidth: CGFloat = 132
  /// Room a row title keeps before its control starts to shrink.
  static let titleMinimumWidth: CGFloat = 150
  static let controlHeight: CGFloat = 28
  static let valueWidth: CGFloat = 52
  static let sliderWidth: CGFloat = controlWidth - valueWidth - 10
}
