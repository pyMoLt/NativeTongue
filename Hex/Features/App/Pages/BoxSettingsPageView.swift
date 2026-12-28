import ComposableArchitecture
import HexCore
import SwiftUI

/// Dictation Box settings: mode defaults, opening timing, window & control behaviour
/// up front; keyboard shortcuts, toolbar customization, typography and reset under Advanced.
struct BoxSettingsPageView: View {
  @Bindable var store: StoreOf<SettingsFeature>

  private var settings: HexSettings { store.hexSettings }
  private var config: DictationBoxConfig { settings.dictationBoxConfig }

  private func configBinding<Value>(_ keyPath: WritableKeyPath<DictationBoxConfig, Value>) -> Binding<Value> {
    Binding(
      get: { store.hexSettings.dictationBoxConfig[keyPath: keyPath] },
      set: { value in store.$hexSettings.withLock { $0.dictationBoxConfig[keyPath: keyPath] = value } }
    )
  }

  var body: some View {
    FlowPage("Dictation Box", subtitle: "Collect, review and route dictations before inserting", symbol: "text.below.photo") {
      FlowGroup("Use the box", footer: "More dictations are appended; selected text is replaced.") {
        toggle("In Literal mode", \.dictationBoxEnabledLiteral, "On by default — review longer or exact texts.")
        toggle("In Normal mode", \.dictationBoxEnabledNormal, "Off by default — text is inserted directly.")
        toggle("In Streaming mode", \.dictationBoxEnabledStreaming, "Live words go into the box instead of typing.")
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

      FlowGroup("Window & controls", footer: "Pin or unpin the box with the pin button or ⌘P.") {
        FlowSegmented(
          selection: configBinding(\.windowBehavior),
          options: DictationBoxWindowBehavior.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("Window layering", caption: config.windowBehavior == .alwaysOnTop
          ? "Stays floating above other windows."
          : "Acts like a normal window.")

        FlowSegmented(
          selection: configBinding(\.buttonLabels),
          options: DictationBoxButtonLabels.allCases.map { FlowOption($0, $0.displayName) }
        )
        .flowRow("Button labels", caption: "Icons only or with labels (e.g. Clean up, Copy, Insert).")

        FlowSegmented(
          selection: configBinding(\.copyClosesBox),
          options: [
            FlowOption(false, "Keep box open"),
            FlowOption(true, "Copy & close"),
          ]
        )
        .flowRow("Copy button", caption: "What happens after copying text from the box (⌘⇧C).")
      }

      FlowAdvancedSection("Advanced", subtitle: "Shortcuts, toolbar, typography and window position") {
        FlowGroup("Keyboard shortcuts", footer: "Also in the box: ⌘⇧C copy, ⌘⇧A AI, ⌘T target, ⌘P pin, ⌘Z / ⌘⇧Z undo and redo.") {
          FlowSegmented(
            selection: configBinding(\.confirmKey),
            options: DictationBoxConfirmKey.allCases.map { FlowOption($0, $0.displayName) }
          )
          .flowRow("Confirm & insert", caption: config.confirmKey == .returnKey
            ? "↩ inserts; ⇧↩ for a line break."
            : config.confirmKey == .commandReturn
              ? "⌘↩ inserts; ↩ is a line break."
              : "Use the Insert button only.")

          FlowSegmented(
            selection: configBinding(\.escapeBehavior),
            options: DictationBoxEscapeBehavior.allCases.map { FlowOption($0, $0.displayName) }
          )
          .flowRow("Escape key", caption: config.escapeBehavior == .closeEmptyOrPrompt
            ? "Closes an empty box; asks before discarding text."
            : "Closes suggestion popovers only; never closes the box.")
        }

        FlowGroup("Customize Standard toolbar", footer: "Hidden controls stay available inside the “…” menu.") {
          Toggle(isOn: configBinding(\.toolbar.showFormattingBar)) {
            FlowLabel("Formatting bar", caption: "Bold, italic, heading, bullets, quotes and case.")
          }
          Toggle(isOn: configBinding(\.toolbar.showFontControls)) {
            FlowLabel("Font & size pickers", caption: "Quick font family and size menus in the toolbar.")
          }
          Toggle(isOn: configBinding(\.toolbar.showSpellingButton)) {
            FlowLabel("Spelling mode button", caption: "Spell out the next dictation letter by letter.")
          }
          Toggle(isOn: configBinding(\.toolbar.showSnippetsButton)) {
            FlowLabel("Snippets button", caption: "Insert snippets from the toolbar (always in “…”).")
          }
          Toggle(isOn: configBinding(\.toolbar.showWordCount)) {
            FlowLabel("Word count", caption: "Show the live word count in the footer.")
          }
        }

        FlowGroup("Voice actions") {
          toggle("Spoken box actions", \.boxVoiceActionsEnabled,
                 "Say “Insert dictation”, “Copy text”, “Clean up with AI”, or “Discard dictation” on its own while the box is open.")
        }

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

        FlowGroup("Window", footer: "Style, size, opacity and colours: Appearance → Dictation Box.") {
          FlowRow("Position and size", caption: "Box back to default size and centre.") {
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
