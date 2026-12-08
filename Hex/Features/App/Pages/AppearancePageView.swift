import ComposableArchitecture
import HexCore
import SwiftUI

/// Appearance: light/dark mode, text size, compact circular Accent colour popover,
/// surfaces and Dictation Box style — every trailing control aligned to `FlowMetrics.controlWidth`.
struct AppearancePageView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  @Environment(\.flowTheme) private var theme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var appearance: AppearanceSettings { store.hexSettings.appearance }

  private func binding<Value>(_ keyPath: WritableKeyPath<AppearanceSettings, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.appearance[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.appearance[keyPath: keyPath] = value } }
    )
  }

  var body: some View {
    FlowPage("Appearance", subtitle: "Theme, text size, accent colour and surfaces for every NativeTongue window", symbol: "paintpalette") {
      preview

      FlowGroup("Display", footer: "Accent colour is used for selections, switches, the menu bar panel, the dictation box and the recording pill.") {
        FlowSegmented(selection: binding(\.colorScheme), options: [
          FlowOption(AppearanceColorScheme.system, "System", systemImage: "circle.lefthalf.filled"),
          FlowOption(.light, "Light", systemImage: "sun.max"),
          FlowOption(.dark, "Dark", systemImage: "moon"),
        ])
        .flowRow("Appearance", caption: "System follows the light or dark setting of your Mac.")

        FlowPicker(
          selection: binding(\.textSize),
          options: AppearanceTextSize.allCases.map { FlowOption($0, textSizeLabel($0)) }
        )
        .flowRow("Text size", caption: appearance.textSize == .system
          ? "Follows macOS Display text size. Icons and rows scale with the text."
          : "Fixed size for NativeTongue. Icons and rows scale with the text.")

        FlowRow("Accent colour", caption: appearance.accent.displayName) {
          AccentColorDotButton(selection: binding(\.accent))
        }
      }

      FlowGroup("Surfaces", footer: reduceTransparency ? "“Reduce transparency” is on in System Settings, so all surfaces are solid." : nil) {
        FlowSegmented(selection: binding(\.glass), options: AppearanceGlass.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Glass", caption: glassCaption)
        FlowSegmented(selection: binding(\.background), options: AppearanceBackground.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Colour field", caption: "The soft background wash behind windows.")
      }

      FlowGroup("Dictation Box", footer: "Every style has the same functions; hidden controls move into the “…” menu.") {
        DictationBoxStylePreview(look: box, accent: box.followsApp ? theme.accent : FlowTheme.colors(for: box.accent).accent)
        FlowSegmented(selection: binding(\.dictationBox.style), options: [
          FlowOption(DictationBoxStyle.standard, "Standard"),
          FlowOption(.compact, "Compact"),
          FlowOption(.minimal, "Minimal"),
        ])
        .flowRow("Style", caption: styleCaption)
      }

      FlowAdvancedSection("Advanced", subtitle: "Motion and dictation box fine-tuning") {
        FlowGroup("Motion", footer: reduceMotion ? "“Reduce motion” is on in System Settings, so transitions are reduced." : nil) {
          FlowSegmented(selection: binding(\.motion), options: AppearanceMotion.allCases.map { FlowOption($0, $0.displayName) })
            .flowRow("Transitions", caption: "Selections and surfaces glide smoothly while interacting.")
        }

        dictationBoxAdvancedGroup
      }
    }
  }

  private func textSizeLabel(_ size: AppearanceTextSize) -> String {
    switch size {
    case .system: "System (macOS)"
    case .extraSmall: "Extra Small (XS)"
    case .small: "Small (S)"
    case .medium: "Medium (M)"
    case .large: "Large (L)"
    case .extraLarge: "Extra Large (XL)"
    case .xxLarge: "XXL"
    }
  }

  // MARK: Dictation Box Advanced

  private var box: DictationBoxAppearance { appearance.dictationBox }

  private var dictationBoxAdvancedGroup: some View {
    FlowGroup("Dictation Box fine-tuning") {
      FlowSliderRow(
        title: "Box scale",
        caption: "Scales the box's text and controls on top of the app text size.",
        valueText: "\(Int((box.clampedScale * 100).rounded())) %",
        value: Binding(
          get: { box.clampedScale },
          set: { value in binding(\.dictationBox.scale).wrappedValue = (value * 20).rounded() / 20 }
        ),
        range: 0.8 ... 1.5
      )

      FlowSliderRow(
        title: "Opacity in the background",
        caption: "While working in another app. Fully opaque again as soon as you click it.",
        valueText: "\(Int((box.clampedInactiveOpacity * 100).rounded())) %",
        value: Binding(
          get: { box.clampedInactiveOpacity },
          set: { value in binding(\.dictationBox.inactiveOpacity).wrappedValue = (value * 20).rounded() / 20 }
        ),
        range: 0.3 ... 1.0
      )

      Toggle(isOn: Binding(
        get: { !box.followsApp },
        set: { own in binding(\.dictationBox.followsApp).wrappedValue = !own }
      )) {
        FlowLabel("Use a separate look for the box", caption: box.followsApp
          ? "Off: the dictation box matches the rest of NativeTongue."
          : "Give the box its own light/dark mode, accent, glass and background.")
      }

      if !box.followsApp {
        FlowSegmented(selection: binding(\.dictationBox.colorScheme), options: [
          FlowOption(AppearanceColorScheme.system, "System", systemImage: "circle.lefthalf.filled"),
          FlowOption(.light, "Light", systemImage: "sun.max"),
          FlowOption(.dark, "Dark", systemImage: "moon"),
        ])
        .flowRow("Box mode", caption: "System follows macOS independently of the app setting.")

        FlowRow("Box accent", caption: box.accent.displayName) {
          AccentColorDotButton(selection: binding(\.dictationBox.accent))
        }

        FlowSegmented(selection: binding(\.dictationBox.glass), options: AppearanceGlass.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Box glass", caption: "Solid gives a calm, opaque box.")

        FlowSegmented(selection: binding(\.dictationBox.background), options: AppearanceBackground.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Box colour field", caption: "Off: a plain white or black surface.")
      }

      if box.style == .minimal {
        colorRow("Minimal background", \.dictationBox.minimalBackground, fallback: .textBackgroundColor)
        colorRow("Minimal text", \.dictationBox.minimalText, fallback: .textColor)
      }
    }
  }

  private var styleCaption: String {
    switch box.style {
    case .standard: "Header, formatting toolbar, editor and footer at a glance."
    case .compact: "One compact control row; formatting lives in the “…” menu."
    case .minimal: "Plain writing surface; controls appear on hover or once there is text."
    }
  }

  /// Own colour for the Minimal style, or the theme's colour ("Theme").
  private func colorRow(_ title: String, _ keyPath: WritableKeyPath<AppearanceSettings, String>, fallback: NSColor) -> some View {
    let value = binding(keyPath)
    return FlowRow(title, caption: value.wrappedValue.isEmpty ? "Follows light or dark mode." : value.wrappedValue) {
      HStack(spacing: 8) {
        if !value.wrappedValue.isEmpty {
          Button("Theme") { value.wrappedValue = "" }
            .buttonStyle(.flowCompact)
        }
        ColorPicker("", selection: Binding(
          get: { Color(nsColor: NSColor(boxHex: value.wrappedValue) ?? fallback) },
          set: { color in value.wrappedValue = NSColor(color).boxHex }
        ), supportsOpacity: false)
        .labelsHidden()
      }
    }
  }

  private var glassCaption: String {
    switch appearance.glass {
    case .clear: "Liquid Glass as macOS draws it; most transparent."
    case .frosted: "Milky glass: calm and easy to read."
    case .solid: "Opaque surfaces without transparency."
    }
  }

  /// Live preview of the current choice.
  private var preview: some View {
    FlowGroup("Preview", grouped: false) {
      ModeSwitch(mode: .normal) { _ in }
        .allowsHitTesting(false)
    }
    .accessibilityHidden(true)
  }
}

/// Compact circular accent swatch; clicking opens a clean popover with all moderate accents.
private struct AccentColorDotButton: View {
  @Binding var selection: AppearanceAccent
  @State private var isPresented = false
  @Environment(\.flowTheme) private var theme

  private let columns = Array(repeating: GridItem(.fixed(62), spacing: 8), count: 4)

  var body: some View {
    let current = FlowTheme.colors(for: selection).accent
    Button {
      isPresented.toggle()
    } label: {
      Circle()
        .fill(current)
        .frame(width: 22 * theme.textScale, height: 22 * theme.textScale)
        .padding(3)
        .overlay(
          Circle()
            .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help("Accent colour: \(selection.displayName) — click to change")
    .accessibilityLabel("Change accent colour (\(selection.displayName))")
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Accent colour")
          .flowFont(.caption, weight: .semibold)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4)
        LazyVGrid(columns: columns, spacing: 12) {
          ForEach(AppearanceAccent.allCases, id: \.self) { accent in
            swatch(accent)
          }
        }
      }
      .padding(14)
    }
  }

  private func swatch(_ accent: AppearanceAccent) -> some View {
    let color = FlowTheme.colors(for: accent).accent
    let selected = selection == accent
    return Button {
      withAnimation(theme.animation(.smooth(duration: 0.22))) {
        selection = accent
      }
      isPresented = false
    } label: {
      VStack(spacing: 5) {
        Circle()
          .fill(color)
          .frame(width: 26, height: 26)
          .overlay {
            if selected {
              Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
            }
          }
          .padding(3)
          .overlay(
            Circle()
              .strokeBorder(selected ? color : Color.primary.opacity(0.12), lineWidth: selected ? 1.8 : 0.7)
          )
        Text(accent.displayName)
          .flowFont(.caption2, weight: selected ? .semibold : .regular)
          .foregroundStyle(selected ? .primary : .secondary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(accent.displayName) accent")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// Schematic preview of the dictation box style (not interactive).
private struct DictationBoxStylePreview: View {
  let look: DictationBoxAppearance
  let accent: Color

  var body: some View {
    let colors = MinimalBoxColors(look)
    HStack {
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 6) {
        switch look.style {
        case .standard:
          HStack(spacing: 6) {
            pill("Literal")
            Text("Whisper Turbo").font(.caption2).foregroundStyle(.secondary)
            Spacer()
          }
          HStack(spacing: 5) {
            ForEach(["bold", "italic", "textformat.size.larger", "list.bullet", "quote.opening", "sparkles"], id: \.self) { symbol in
              Image(systemName: symbol).font(.caption2)
            }
            Spacer()
            Text("Rich Text").font(.caption2).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(Color.secondary.opacity(0.12), in: Capsule())
          sampleText.padding(8).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          HStack { Text("12 words").font(.caption2).foregroundStyle(.tertiary); Spacer(); buttons }
        case .compact:
          HStack(spacing: 6) {
            Image(systemName: "paragraphsign").font(.caption2).foregroundStyle(accent)
            Text("DE").font(.caption2.monospaced())
            Spacer()
            Image(systemName: "sparkles").font(.caption2)
            Image(systemName: "ellipsis.circle").font(.caption2)
            buttons
          }
          sampleText.padding(8).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        case .minimal:
          HStack(spacing: 6) {
            Circle().fill(accent).frame(width: 6, height: 6)
            Spacer()
            Image(systemName: "ellipsis.circle").font(.caption2)
            buttons
          }
          sampleText
            .foregroundStyle(colors.text.map { Color(nsColor: $0) } ?? Color.primary)
        }
      }
      .padding(10)
      .frame(width: look.style == .standard ? 300 : look.style == .compact ? 250 : 220)
      .background(previewBackground(colors), in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.22)))
      .modifier(PreviewScheme(scheme: (look.style == .minimal ? colors.scheme : nil) ?? ownScheme))
      .scaleEffect(look.clampedScale, anchor: .center)
      .frame(height: 146 * max(1, look.clampedScale))
      Spacer(minLength: 0)
    }
    .padding(14)
    .accessibilityHidden(true)
  }

  /// Own light/dark mode of the box (own look), as the preview's colour scheme.
  private var ownScheme: ColorScheme? {
    switch look.ownColorScheme {
    case .light: .light
    case .dark: .dark
    case .system: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .dark : .light
    case nil: nil
    }
  }

  private var sampleText: some View {
    Text("The report is complete. Let us review the next steps tomorrow.").font(.caption)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var buttons: some View {
    HStack(spacing: 4) {
      Image(systemName: "xmark").font(.caption2.weight(.semibold))
      Image(systemName: "checkmark").font(.caption2.weight(.semibold)).foregroundStyle(.white)
        .padding(.horizontal, 6).padding(.vertical, 2).background(accent, in: Capsule())
    }
  }

  private func pill(_ text: String) -> some View {
    Text(text).font(.caption2.weight(.semibold)).foregroundStyle(accent)
      .padding(.horizontal, 6).padding(.vertical, 2)
      .background(accent.opacity(0.14), in: Capsule())
  }

  private func previewBackground(_ colors: MinimalBoxColors) -> AnyShapeStyle {
    if look.style == .minimal || (!look.followsApp && look.glass == .solid) {
      return AnyShapeStyle(colors.background ?? Color(nsColor: .textBackgroundColor))
    }
    return AnyShapeStyle(.regularMaterial)
  }
}

/// Light or dark preview only for a Minimal box with its own background colour.
private struct PreviewScheme: ViewModifier {
  let scheme: ColorScheme?

  func body(content: Content) -> some View {
    if let scheme { content.environment(\.colorScheme, scheme) } else { content }
  }
}
