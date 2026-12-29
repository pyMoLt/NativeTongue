import ComposableArchitecture
import HexCore
import Inject
import SwiftUI

/// Text → Formatting: what shapes the final text. Number, code and cursor rules for dictation
/// (Normal and Literal) and Streaming side by side, removed words, and global overrides.
struct WordRemappingsView: View {
	@ObserveInjection var inject
	@Bindable var store: StoreOf<SettingsFeature>
	@FocusState private var isScratchpadFocused: Bool

	var body: some View {
		FlowPage("Formatting", subtitle: "Numbers, spacing, casing and removed words", symbol: "textformat") {
			previewSection
			rulesSection
			removalsSection
			FlowAdvancedSection("Advanced", subtitle: "Global casing and punctuation overrides") {
				outputFormattingSection
			}
		}
		.onDisappear {
			store.send(.setRemappingScratchpadFocused(false))
		}
		.enableInjection()
	}

	private var previewSection: some View {
		FlowGroup("Preview", footer: "Word replacements live in Vocabulary.", grouped: false) {
			HStack(alignment: .center, spacing: 10) {
				TextField("Type or speak a sample…", text: $store.remappingScratchpadText)
					.flowField()
					.focused($isScratchpadFocused)
					.onChange(of: isScratchpadFocused) { _, newValue in
						store.send(.setRemappingScratchpadFocused(newValue))
					}
				Image(systemName: "arrow.right")
					.foregroundStyle(.tertiary)
				Text(previewText.isEmpty ? "—" : previewText)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.horizontal, 12)
					.padding(.vertical, 7)
					.flowSurface(RoundedRectangle(cornerRadius: 10, style: .continuous), highlighted: true)
					.accessibilityLabel("Result")
			}
		}
	}

	private var removalsSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			FlowGroup("Remove words") {
				Toggle(isOn: Binding(
					get: { store.hexSettings.wordRemovalsEnabled },
					set: { store.send(.setWordRemovalsEnabled($0)) }
				)) {
					FlowLabel("Remove matching words", caption: "Regular expressions, applied to every transcript.")
				}
				ForEach(store.hexSettings.wordRemovals) { removal in
					RemovalRow(removal: removalBinding(for: removal)) {
						store.send(.removeWordRemoval(removal.id))
					}
				}
			}
			HStack {
				Spacer()
				Button {
					store.send(.addWordRemoval)
				} label: {
					Label("Add pattern", systemImage: "plus")
				}
				.buttonStyle(.flow)
			}
		}
	}

	/// One row per rule with a switch for dictation and one for Streaming; each switch keeps
	/// its own stored value, as before.
	private var rulesSection: some View {
		FlowGroup("Formatting rules", footer: "Dictation = Normal and Literal. Profiles can override “Code & file names”.") {
			FlowRow("") {
				HStack(spacing: 0) {
					Text("Dictation").flowFont(.caption, weight: .semibold).foregroundStyle(.secondary).frame(width: 86)
					Text("Streaming").flowFont(.caption, weight: .semibold).foregroundStyle(.secondary).frame(width: 86)
				}
			}
			ruleRow(
				"Format numbers and units", caption: "“two point five milligrams” → 2.5 mg, dates, percentages.",
				dictation: \.numberFormattingEnabled, streaming: \.streaming.formatNumbers
			)
			ruleRow(
				"Code & file names", caption: "File names, camelCase, snake_case, backticks, /commands.",
				dictation: \.agentFormattingEnabled, streaming: \.streaming.codeFormatting
			)
			ruleRow(
				"Adapt spacing and capitals at the cursor",
				caption: "No double spaces, matching capitals mid-sentence. Uses context analysis when it is on.",
				dictation: \.textProcessing.smartInlineContext, streaming: \.streaming.adaptSpacingAndCase,
				alsoSet: \.postProcessing.context.continuation
			)
		}
	}

	private func ruleRow(
		_ title: String, caption: String,
		dictation: WritableKeyPath<HexSettings, Bool>, streaming: WritableKeyPath<HexSettings, Bool>,
		alsoSet: WritableKeyPath<HexSettings, Bool>? = nil
	) -> some View {
		FlowRow(title, caption: caption) {
			HStack(spacing: 0) {
				Toggle(title, isOn: Binding(
					get: { store.hexSettings[keyPath: dictation] },
					set: { value in
						store.$hexSettings.withLock { settings in
							settings[keyPath: dictation] = value
							if let alsoSet { settings[keyPath: alsoSet] = value }
						}
					}
				))
				.toggleStyle(.switch)
				.labelsHidden()
				.accessibilityLabel(String(localized: "\(title.uiLocalized), dictation"))
				.frame(width: 86)
				Toggle(title, isOn: Binding(
					get: { store.hexSettings[keyPath: streaming] },
					set: { value in store.$hexSettings.withLock { $0[keyPath: streaming] = value } }
				))
				.toggleStyle(.switch)
				.labelsHidden()
				.accessibilityLabel(String(localized: "\(title.uiLocalized), Streaming"))
				.frame(width: 86)
			}
		}
	}

	private var outputFormattingSection: some View {
		FlowGroup("Output formatting") {
			Toggle(isOn: Binding(
				get: { store.hexSettings.lowercaseTranscripts },
				set: { store.send(.setLowercaseTranscripts($0)) }
			)) {
				FlowLabel("Lowercase output")
			}
			Toggle(isOn: Binding(
				get: { store.hexSettings.removePunctuation },
				set: { store.send(.setRemovePunctuation($0)) }
			)) {
				FlowLabel("Remove punctuation")
			}
		}
	}

	private func removalBinding(for removal: WordRemoval) -> Binding<WordRemoval> {
		return Binding(
			get: {
				store.hexSettings.wordRemovals.first { $0.id == removal.id } ?? removal
			},
			set: { store.send(.updateWordRemoval($0)) }
		)
	}

	private var previewText: String {
		var output = store.remappingScratchpadText
		if store.hexSettings.wordRemovalsEnabled {
			output = WordRemovalApplier.apply(output, removals: store.hexSettings.wordRemovals)
		}
		output = WordRemappingApplier.apply(output, remappings: store.hexSettings.wordRemappings)
		output = TranscriptFormattingApplier.apply(
			output,
			lowercase: store.hexSettings.lowercaseTranscripts,
			removePunctuation: store.hexSettings.removePunctuation
		)
		return output
	}
}

private struct RemovalRow: View {
	@Binding var removal: WordRemoval
	var onDelete: () -> Void

	var body: some View {
		HStack(spacing: 10) {
			Toggle("", isOn: $removal.isEnabled)
				.labelsHidden()
				.toggleStyle(.checkbox)
				.accessibilityLabel("Enable \(removal.pattern.isEmpty ? "removal" : removal.pattern)")
			TextField("Regex pattern", text: $removal.pattern)
				.textFieldStyle(.plain)
				.flowFont(.body, monospaced: true)
			Button(role: .destructive, action: onDelete) {
				Image(systemName: "trash")
			}
			.buttonStyle(.flowQuiet)
			.help("Delete removal")
		}
		.padding(FlowMetrics.rowInsets)
		.frame(minHeight: FlowMetrics.rowMinHeight)
	}
}
