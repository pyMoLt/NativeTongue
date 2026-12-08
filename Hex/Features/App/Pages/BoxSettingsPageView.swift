import ComposableArchitecture
import HexCore
import SwiftUI

/// Dictation Box settings: mode defaults, opening timing and output format up front;
/// font styling, auto-close timer and window reset under Advanced.
struct BoxSettingsPageView: View {
  @Bindable var store: StoreOf<SettingsFeature>

  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("Dictation Box", subtitle: "Collect and review dictations before inserting with ✓", symbol: "text.below.photo") {
      FlowGroup("Use the box", footer: "Further dictations are appended; selected text is replaced. Only ✓ and ✕ confirm or discard.") {
        toggle("In Literal mode", \.dictationBoxEnabledLiteral, "On by default — review longer or exact texts.")
        toggle("In Normal mode", \.dictationBoxEnabledNormal, "Off by default — text is inserted directly.")
      }

      FlowGroup("Opening & format") {
        FlowSegmented(selection: Binding(
          get: { settings.boxOpenTiming },
          set: { value in store.$hexSettings.withLock { $0.boxOpenTiming = value } }
        ), options: [
          FlowOption(DictationBoxOpenTiming.afterFirstDictation, "After dictation"),
          FlowOption(.immediately, "On key press"),
        ])
        .flowRow("Opens", caption: settings.boxOpenTiming == .afterFirstDictation
          ? "Appears with the text of your first dictation."
          : "Appears as soon as you press the dictation key.")

        FlowPicker(
          selection: Binding(
            get: { settings.boxOutputFormat },
            set: { value in store.$hexSettings.withLock { $0.boxOutputFormat = value } }
          ),
          options: [
            FlowOption(OutputFormat.richText, "Rich Text (Word, Pages, Mail)"),
            FlowOption(.markdown, "Markdown"),
            FlowOption(.plainText, "Plain text"),
          ]
        )
        .flowRow("Insert as")
      }

      FlowAdvancedSection("Advanced", subtitle: "Typography, auto-close timing and window position") {
        if settings.boxOpenTiming == .immediately {
          FlowGroup("Timing") {
            FlowStepperRow(
              title: "Close empty box",
              caption: "Closes if nothing was dictated and no recording starts.",
              valueText: "\(Int(settings.boxAutoCloseSeconds)) s",
              value: Binding(
                get: { Int(settings.boxAutoCloseSeconds.rounded()) },
                set: { value in store.$hexSettings.withLock { $0.boxAutoCloseSeconds = Double(value) } }
              ),
              range: 1 ... 10
            )
          }
        }

        FlowGroup("Typography") {
          FlowPicker(
            selection: Binding(
              get: { settings.boxFontName },
              set: { value in store.$hexSettings.withLock { $0.boxFontName = value } }
            ),
            options: BoxTextStyle.fontChoices.map { FlowOption($0.name, $0.title) }
          )
          .flowRow("Font")

          FlowSliderRow(
            title: "Font size",
            valueText: "\(Int(settings.boxFontSize)) pt",
            value: Binding(
              get: { settings.boxFontSize },
              set: { value in store.$hexSettings.withLock { $0.boxFontSize = value.rounded() } }
            ),
            range: 11 ... 28,
            step: 1
          )

          Text("The quick brown fox jumps over the lazy dog.")
            .font(Font(BoxTextStyle.baseFont(name: settings.boxFontName, size: settings.boxFontSize)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FlowMetrics.rowInsets)
        }

        FlowGroup("Window", footer: "Style, scale, opacity and colours live under Appearance → Dictation Box.") {
          FlowRow("Position and size", caption: "Moves the box back to the default size and centre position.") {
            Button("Reset") {
              NotificationCenter.default.post(name: .resetDictationBoxPosition, object: nil)
            }
            .buttonStyle(.flow)
          }
        }
      }
    }
  }

  private func toggle(_ title: String, _ keyPath: WritableKeyPath<HexSettings, Bool>, _ caption: String) -> some View {
    Toggle(isOn: Binding(
      get: { settings[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0[keyPath: keyPath] = value } }
    )) {
      FlowLabel(title, caption: caption)
    }
  }
}

extension Notification.Name {
  static let resetDictationBoxPosition = Notification.Name("LocalASR.resetDictationBoxPosition")
}
