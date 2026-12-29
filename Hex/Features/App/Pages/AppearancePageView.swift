import ComposableArchitecture
import HexCore
import SwiftUI

/// Appearance: light/dark mode, text size, compact circular Accent colour popover, surfaces and
/// the Dictation Box's look (style, font, size, scale; colours under Advanced).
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
    FlowPage("Appearance", subtitle: "Theme, text size, accent colour and surfaces", symbol: "paintpalette") {
      preview

      FlowGroup("Display", footer: "Used for selections, switches, the menu bar panel, the box and the recording pill.") {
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
          ? "Follows the macOS text size."
          : "Fixed size. Icons and rows scale with the text.")

        FlowRow("Accent colour", caption: appearance.accent.displayName) {
          AccentColorDotButton(selection: binding(\.accent))
        }
      }

      FlowGroup("Surfaces", footer: reduceTransparency ? "“Reduce transparency” is on, so surfaces are solid." : nil) {
        FlowSegmented(selection: binding(\.glass), options: AppearanceGlass.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Glass", caption: glassCaption)
        FlowSegmented(selection: binding(\.background), options: AppearanceBackground.allCases.map { FlowOption($0, $0.displayName) })
          .flowRow("Colour field", caption: "The soft background wash behind windows.")
      }

      FlowGroup("Dictation Box", footer: "All styles can do the same; hidden controls are in “…”.") {
        DictationBoxStylePreview(look: box, accent: box.followsApp ? theme.accent : FlowTheme.colors(for: box.accent).accent)
        FlowSegmented(selection: binding(\.dictationBox.style), options: [
          FlowOption(DictationBoxStyle.standard, "Standard"),
          FlowOption(.compact, "Compact"),
          FlowOption(.minimal, "Minimal"),
          FlowOption(.tape, "Tape"),
        ], width: 316)
        .flowRow("Style", caption: styleCaption)

        FlowPicker(
          selection: Binding(
            get: { store.hexSettings.boxFontName },
            set: { value in store.$hexSettings.withLock { $0.boxFontName = value } }
          ),
          options: BoxTextStyle.fontChoices.map { FlowOption($0.name, $0.title) }
        )
        .flowRow("Font")

        FlowSliderRow(
          title: "Font size",
          valueText: "\(Int(store.hexSettings.boxFontSize)) pt",
          value: Binding(
            get: { store.hexSettings.boxFontSize },
            set: { value in store.$hexSettings.withLock { $0.boxFontSize = value.rounded() } }
          ),
          range: 11 ... 28,
          step: 1
        )

        boxScaleRow
      }

      IconChoiceGroup(
        appIcon: binding(\.appIcon),
        menuBarIcon: binding(\.menuBarIcon)
      )

      FlowAdvancedSection("Advanced", subtitle: "Motion and dictation box fine-tuning") {
        FlowGroup("Motion", footer: reduceMotion ? "“Reduce motion” is on, so transitions are reduced." : nil) {
          FlowSegmented(selection: binding(\.motion), options: AppearanceMotion.allCases.map { FlowOption($0, $0.displayName) })
            .flowRow("Transitions", caption: "Selections and surfaces glide smoothly.")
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
        title: "Opacity in the background",
        caption: "While you work in another app; solid again on click.",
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
          ? "Off: the box looks like the rest of the app."
          : "Own look for the box: accent, glass and background.")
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

  private var boxScaleRow: some View {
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
  }

  private var styleCaption: String {
    switch box.style {
    case .standard: "Header, toolbar, editor and footer."
    case .compact: "One compact row; formatting is in “…”."
    case .minimal: "Plain writing surface; controls appear on hover or with text."
    case .tape: "Waveform with playback, scrubbing and synced text."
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

  /// Live miniature preview of NativeTongue responding to theme, accent, glass, colour field and text size.
  private var preview: some View {
    FlowGroup("Preview", grouped: false) {
      AppearanceLiveAppPreview()
    }
    .accessibilityHidden(true)
  }
}

/// Live non-interactive miniature preview of the app window, recording pill and mode HUD.
private struct AppearanceLiveAppPreview: View {
  @Environment(\.flowTheme) private var theme
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    VStack(spacing: 10) {
      // Mini macOS Flow window
      VStack(spacing: 0) {
        // Window bar
        HStack(spacing: 6) {
          ForEach(0 ..< 3, id: \.self) { idx in
            Circle()
              .fill(Color.primary.opacity(dark ? 0.16 : 0.14))
              .frame(width: 8, height: 8)
          }
          Spacer()
          HStack(spacing: 5) {
            Image(systemName: "waveform")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(theme.accent)
            Text("NativeTongue")
              .flowFont(.caption2, weight: .semibold)
              .foregroundStyle(.secondary)
          }
          Spacer()
          // Visual balance for the 3 dots on the left
          Color.clear.frame(width: 36, height: 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)

        HStack(alignment: .top, spacing: 10) {
          // Mini Flow sidebar
          VStack(alignment: .leading, spacing: 4) {
            sidebarRow("Overview", symbol: "mic.fill", active: true)
            sidebarRow("Models", symbol: "square.stack.3d.up", active: false)
            sidebarRow("Post-Processing", symbol: "sparkles", active: false)
            sidebarRow("Files", symbol: "doc.text", active: false)
          }
          .padding(6)
          .frame(width: 112)
          .flowSurface(RoundedRectangle(cornerRadius: 11, style: .continuous))

          // Mini content column
          VStack(spacing: 8) {
            // Compact mode strip
            HStack(spacing: 6) {
              miniModeChip("Normal", symbol: "waveform", active: true)
              miniModeChip("Literal", symbol: "paragraphsign", active: false)
              miniModeChip("Streaming", symbol: "dot.radiowaves.left.and.right", active: false)
            }
            .padding(4)
            .flowSurface(RoundedRectangle(cornerRadius: 11, style: .continuous))

            // Grouped card with accent switch, segmented control & primary button
            VStack(spacing: 0) {
              HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                  Text("Cohere Transcribe 2")
                    .flowFont(.caption, weight: .semibold)
                    .lineLimit(1)
                  Text("Local · Ready")
                    .flowFont(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                // Mini active accent switch
                Capsule()
                  .fill(theme.accent)
                  .frame(width: 28, height: 16)
                  .overlay(alignment: .trailing) {
                    Circle()
                      .fill(.white)
                      .frame(width: 12, height: 12)
                      .padding(2)
                  }
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 8)

              Divider().opacity(0.5)

              HStack(spacing: 8) {
                HStack(spacing: 2) {
                  Text("Balanced")
                    .flowFont(.caption2, weight: .medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                  Text("Auto")
                    .flowFont(.caption2, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.accent, in: Capsule())
                  Text("Max")
                    .flowFont(.caption2, weight: .medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
                .padding(2)
                .background(Color.primary.opacity(dark ? 0.08 : 0.06), in: Capsule())

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                  Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                  Text("Insert")
                    .flowFont(.caption2, weight: .semibold)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.accent, in: Capsule())
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
            }
            .flowCard()
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
      }
      .background { FlowBackdrop(variant: 0) }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(Color.primary.opacity(dark ? 0.14 : 0.10), lineWidth: 1)
      )

      // Bottom strip: Mini Recording Pill & Mode HUD Pill
      HStack(spacing: 10) {
        HStack(spacing: 7) {
          Circle()
            .fill(theme.accent)
            .frame(width: 7, height: 7)
          LevelBars(level: 0.045)
            .tint(theme.accent)
            .scaleEffect(0.8)
          Text("0:12")
            .flowFont(.caption2, weight: .medium, monospacedDigit: true)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .flowSurface(Capsule())

        HStack(spacing: 7) {
          Image(systemName: "paragraphsign")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(theme.accent)
          Text("Literal")
            .flowFont(.caption2, weight: .semibold)
          Rectangle()
            .fill(Color.primary.opacity(0.18))
            .frame(width: 1, height: 10)
          Text("Whisper Turbo")
            .flowFont(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .flowSurface(Capsule())

        Spacer(minLength: 0)
      }
    }
    .allowsHitTesting(false)
  }

  private func sidebarRow(_ title: String, symbol: String, active: Bool) -> some View {
    HStack(spacing: 6) {
      Image(systemName: symbol)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(active ? theme.accent : .secondary)
        .frame(width: 13)
      Text(title.uiLocalized)
        .flowFont(.caption2, weight: active ? .semibold : .regular)
        .foregroundStyle(active ? .primary : .secondary)
        .lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 5)
    .background(active ? theme.accent.opacity(0.16) : .clear, in: Capsule())
  }

  private func miniModeChip(_ title: String, symbol: String, active: Bool) -> some View {
    HStack(spacing: 4) {
      Image(systemName: symbol)
        .font(.system(size: 10, weight: .semibold))
      Text(title.uiLocalized)
        .flowFont(.caption2, weight: active ? .semibold : .medium)
        .lineLimit(1)
    }
    .foregroundStyle(active ? .white : .secondary)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 5)
    .background(active ? theme.accent : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        Text(accent.displayName.uiLocalized)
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
        case .tape:
          HStack(spacing: 6) {
            pill("Tape")
            Text("00:42 / 01:18").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: "play.fill").font(.caption2).foregroundStyle(accent)
            Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(.secondary)
            buttons
          }
          ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .fill(Color.secondary.opacity(0.1))
            HStack(spacing: 2) {
              ForEach([6, 12, 18, 10, 22, 16, 8, 20, 24, 14, 18, 12, 6, 16, 20, 10, 14, 8, 18, 12, 16, 22, 10, 8].indices, id: \.self) { i in
                let heights: [CGFloat] = [6, 12, 18, 10, 22, 16, 8, 20, 24, 14, 18, 12, 6, 16, 20, 10, 14, 8, 18, 12, 16, 22, 10, 8]
                Capsule()
                  .fill(i < 13 ? accent.opacity(0.85) : accent.opacity(0.35))
                  .frame(width: 3, height: heights[i])
              }
            }
            Rectangle()
              .fill(Color.primary.opacity(0.85))
              .frame(width: 1.2, height: 28)
              .offset(x: 8)
          }
          .frame(height: 30)
          sampleText.padding(7).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
      }
      .padding(10)
      .frame(width: (look.style == .standard || look.style == .tape) ? 300 : look.style == .compact ? 250 : 220)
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
    Text(text.uiLocalized).font(.caption2.weight(.semibold)).foregroundStyle(accent)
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

// MARK: - Icons

/// App icon and menu bar symbol, each chosen from tiles with a preview; independent of each other.
private struct IconChoiceGroup: View {
  @Binding var appIcon: AppIconChoice
  @Binding var menuBarIcon: MenuBarIconChoice
  @Environment(\.flowTheme) private var theme

  var body: some View {
    FlowGroup("Icons", footer: "The app icon changes in the Dock, the app switcher and About; Finder and Launchpad keep the standard icon.") {
      FlowBlock {
        VStack(alignment: .leading, spacing: 10) {
          Text("App icon").flowFont(.callout, weight: .medium)
          HStack(spacing: 10) {
            ForEach(AppIconChoice.allCases, id: \.self) { choice in
              tile(selected: appIcon == choice, title: Self.title(choice)) {
                appIconImage(choice)
                  .resizable()
                  .interpolation(.high)
                  .frame(width: 52 * theme.textScale, height: 52 * theme.textScale)
              } action: { appIcon = choice }
            }
          }
        }
      }
      FlowBlock {
        VStack(alignment: .leading, spacing: 10) {
          Text("Menu bar icon").flowFont(.callout, weight: .medium)
          HStack(spacing: 10) {
            ForEach(MenuBarIconChoice.allCases, id: \.self) { choice in
              tile(selected: menuBarIcon == choice, title: Self.title(choice)) {
                HStack(spacing: 4 * theme.textScale) {
                  ForEach(MenuBarIconChoice.State.allCases, id: \.self) { state in
                    Image(choice.assetName(state))
                      .renderingMode(.template)
                      .resizable()
                      .frame(width: 16 * theme.textScale, height: 16 * theme.textScale)
                  }
                }
                .foregroundStyle(.primary)
                .frame(height: 52 * theme.textScale)
              } action: { menuBarIcon = choice }
            }
          }
          Text("Rest, Literal, recording and processing.").flowFont(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func appIconImage(_ choice: AppIconChoice) -> Image {
    if let name = choice.assetName { return Image(name) }
    // The bundle's own icon, also while another icon is shown in the Dock.
    return Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
  }

  private func tile(selected: Bool, title: String, @ViewBuilder preview: () -> some View, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        preview()
        Text(title.uiLocalized)
          .flowFont(.caption, weight: selected ? .semibold : .regular)
          .foregroundStyle(selected ? .primary : .secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .padding(8)
      .frame(maxWidth: .infinity)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? theme.accent.opacity(0.12) : Color.primary.opacity(0.04))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(selected ? theme.accent : Color.clear, lineWidth: 2)
      )
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title.uiLocalized)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  static func title(_ choice: AppIconChoice) -> String {
    switch choice {
    case .standard: "Standard"
    case .wave: "Wave"
    case .bubble: "Speech bubble"
    case .speechToText: "Speech to text"
    }
  }

  static func title(_ choice: MenuBarIconChoice) -> String {
    switch choice {
    case .standard: "Standard"
    case .wave: "Wave"
    case .bubble: "Bubble"
    case .monogram: "Monogram"
    }
  }
}
