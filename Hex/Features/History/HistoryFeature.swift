import AVFoundation
import AppKit
import ComposableArchitecture
import Dependencies
import HexCore
import Inject
import SwiftUI

private let historyLogger = HexLog.history

// MARK: - Date Extensions

extension Date {
	func relativeFormatted() -> String {
		let calendar = Calendar.current
		let now = Date()
		
		if calendar.isDateInToday(self) {
			return "Today"
		} else if calendar.isDateInYesterday(self) {
			return "Yesterday"
		} else if let daysAgo = calendar.dateComponents([.day], from: self, to: now).day, daysAgo < 7 {
			let formatter = DateFormatter()
			formatter.dateFormat = "EEEE" // Day of week
			return formatter.string(from: self)
		} else {
			let formatter = DateFormatter()
			formatter.dateStyle = .medium
			formatter.timeStyle = .none
			return formatter.string(from: self)
		}
	}
}

// MARK: - Models

extension SharedReaderKey
	where Self == FileStorageKey<TranscriptionHistory>.Default
{
	static var transcriptionHistory: Self {
		Self[
			.fileStorage(.transcriptionHistoryURL),
			default: .init()
		]
	}
}

// MARK: - Storage Migration

extension URL {
	static var transcriptionHistoryURL: URL {
		get {
			URL.hexMigratedFileURL(named: "transcription_history.json")
		}
	}
}

class AudioPlayerController: NSObject, AVAudioPlayerDelegate {
	private var player: AVAudioPlayer?
	private let (playbackFinishedStream, playbackFinishedContinuation) = AsyncStream<Void>.makeStream()

	func play(url: URL) throws {
		let player = try AVAudioPlayer(contentsOf: url)
		player.delegate = self
		self.player = player
		player.play()
	}

	func stop() {
		player?.stop()
		player = nil
		finishPlayback()
	}

	func waitForPlaybackToFinish() async {
		for await _ in playbackFinishedStream {}
	}

	// AVAudioPlayerDelegate method
	func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
		guard self.player === player else { return }
		self.player = nil
		finishPlayback()
	}

	private func finishPlayback() {
		playbackFinishedContinuation.finish()
	}
}

// MARK: - History Feature

@Reducer
struct HistoryFeature {
	@ObservableState
	struct State: Equatable {
		@Shared(.transcriptionHistory) var transcriptionHistory: TranscriptionHistory
		var playingTranscriptID: UUID?
		var playbackID: UUID?
		var audioPlayerController: AudioPlayerController?

		mutating func stopAudioPlayback() {
			audioPlayerController?.stop()
			audioPlayerController = nil
			playingTranscriptID = nil
			playbackID = nil
		}
	}

	enum Action {
		case playTranscript(UUID)
		case stopPlayback
		case copyToClipboard(String)
		case deleteTranscript(UUID)
		case deleteAllTranscripts
		case confirmDeleteAll
		/// General → Storage → Delete history…
		case deleteHistory(HistoryDeletionRange, HistoryDeletionKind)
		case exportAudio(UUID)
		case playbackFinished(UUID)
		case navigateToSettings
		case quickLearnWord(LexiconEntry)
	}

	@Dependency(\.pasteboard) var pasteboard
	@Dependency(\.transcriptPersistence) var transcriptPersistence
	@Dependency(\.lexicon) var lexicon

	private func deleteAudioEffect(for transcripts: [Transcript]) -> Effect<Action> {
		.run { [transcriptPersistence] _ in
			for transcript in transcripts {
				try? await transcriptPersistence.deleteAudio(transcript)
			}
		}
	}

	var body: some ReducerOf<Self> {
		Reduce { state, action in
			switch action {
			case let .playTranscript(id):
				if state.playingTranscriptID == id {
					// Stop playback if tapping the same transcript
					state.stopAudioPlayback()
					return .none
				}

				// Stop any existing playback
				state.stopAudioPlayback()

				// Find the transcript and play its audio
				guard let transcript = state.transcriptionHistory.history.first(where: { $0.id == id }) else {
					return .none
				}

				do {
					let controller = AudioPlayerController()
					try controller.play(url: transcript.audioPath)
					let playbackID = UUID()

					state.audioPlayerController = controller
					state.playingTranscriptID = id
					state.playbackID = playbackID

					return .run { send in
						await controller.waitForPlaybackToFinish()
						await send(.playbackFinished(playbackID))
					}
				} catch {
					historyLogger.error("Failed to play audio: \(error.localizedDescription)")
					return .none
				}

			case .stopPlayback:
				state.stopAudioPlayback()
				return .none

			case let .playbackFinished(playbackID):
				guard state.playbackID == playbackID else { return .none }
				state.stopAudioPlayback()
				return .none

			case let .copyToClipboard(text):
				return .run { [pasteboard] _ in
					await pasteboard.copy(text)
				}

			case let .deleteTranscript(id):
				guard let index = state.transcriptionHistory.history.firstIndex(where: { $0.id == id }) else {
					return .none
				}

				let transcript = state.transcriptionHistory.history[index]

				if state.playingTranscriptID == id {
					state.stopAudioPlayback()
				}

				_ = state.$transcriptionHistory.withLock { history in
					history.history.remove(at: index)
				}

				return deleteAudioEffect(for: [transcript])

			case .deleteAllTranscripts:
				return .send(.confirmDeleteAll)

			case .confirmDeleteAll:
				let transcripts = state.transcriptionHistory.history
				state.stopAudioPlayback()

				state.$transcriptionHistory.withLock { history in
					history.history.removeAll()
				}

				return deleteAudioEffect(for: transcripts)
				
			case let .deleteHistory(range, kind):
				state.stopAudioPlayback()
				let affected = state.$transcriptionHistory.withLock { $0.delete(range, kind) }
				return deleteAudioEffect(for: affected)

			case let .exportAudio(id):
				guard let transcript = state.transcriptionHistory.history.first(where: { $0.id == id }),
				      TranscriptionHistory.hasRecording(transcript) else { return .none }
				let source = transcript.audioPath
				let name = Self.exportFileName(for: transcript)
				return .run { _ in
					await MainActor.run {
						let panel = NSSavePanel()
						panel.nameFieldStringValue = name
						panel.canCreateDirectories = true
						guard panel.runModal() == .OK, let target = panel.url else { return }
						try? Self.exportRecording(source, to: target)
					}
				}

			case .navigateToSettings:
				// This will be handled by the parent reducer
				return .none

			case let .quickLearnWord(entry):
				return .run { [lexicon] _ in
					try? await lexicon.addUserEntries([entry])
				}
			}
		}
	}
}

struct TranscriptView: View {
	let transcript: Transcript
	let isPlaying: Bool
	let defaultLanguage: String
	let appearance: AppearanceSettings
	let onPlay: () -> Void
	let onCopy: () -> Void
	let onDelete: () -> Void
	let onQuickLearn: (LexiconEntry) -> Void
	var onExportAudio: (() -> Void)?
	@State private var isShowingQuickLearn = false

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(transcript.text)
				.flowFont(.body)
				.lineLimit(nil)
				.fixedSize(horizontal: false, vertical: true)
				.textSelection(.enabled)
				.padding(.horizontal, 16)
				.padding(.top, 14)
				.padding(.bottom, 6)

			HStack {
				HStack(spacing: 6) {
					// App icon and name
					if let bundleID = transcript.sourceAppBundleID,
					   let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
						Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
							.resizable()
							.frame(width: 14, height: 14)
						if let appName = transcript.sourceAppName {
							Text(appName)
						}
						Text("•")
					}
					
					Image(systemName: "clock")
					Text(transcript.timestamp.relativeFormatted())
					Text("•")
					Text(transcript.timestamp.formatted(date: .omitted, time: .shortened))
					Text("•")
					Text(String(format: "%.1fs", transcript.duration))
				}
				.flowFont(.caption)
				.foregroundStyle(.secondary)

				Spacer()

				HStack(spacing: 10) {
					Button {
						isShowingQuickLearn = true
					} label: {
						Image(systemName: "character.book.closed")
					}
					.buttonStyle(.plain)
					.foregroundStyle(.secondary)
					.help("Add a word from this transcript to your vocabulary")
					.accessibilityLabel("Add word to vocabulary")
					.popover(isPresented: $isShowingQuickLearn, arrowEdge: .bottom) {
						QuickLearnPopover(
							transcriptText: transcript.text,
							defaultLanguage: defaultLanguage,
							onSave: onQuickLearn,
							onDismiss: { isShowingQuickLearn = false }
						)
						.flowThemed(appearance)
					}

					Button {
						onCopy()
						showCopyAnimation()
					} label: {
						HStack(spacing: 4) {
							Image(systemName: showCopied ? "checkmark" : "doc.on.doc.fill")
							if showCopied {
								Text("Copied").flowFont(.caption)
							}
						}
					}
					.buttonStyle(.plain)
					.foregroundStyle(showCopied ? .green : .secondary)
					.help("Copy to clipboard")

					if TranscriptionHistory.hasRecording(transcript) {
						Button(action: onPlay) {
							Image(systemName: isPlaying ? "stop.fill" : "play.fill")
						}
						.buttonStyle(.plain)
						.foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
						.help(isPlaying ? "Stop playback" : "Play audio")
						if let onExportAudio {
							Button(action: onExportAudio) {
								Image(systemName: "square.and.arrow.up")
							}
							.buttonStyle(.plain)
							.foregroundStyle(.secondary)
							.help("Export audio…")
						}
					}

					Button(action: onDelete) {
						Image(systemName: "trash.fill")
					}
					.buttonStyle(.plain)
					.foregroundStyle(.secondary)
					.help("Delete transcript")
				}
				.flowFont(.subheadline)
			}
			.frame(height: 20)
			.padding(.horizontal, 16)
			.padding(.bottom, 12)
		}
		.flowPanel()
		.contextMenu {
			Button("Copy", action: onCopy)
			Button("Add word to vocabulary…") { isShowingQuickLearn = true }
			if let onExportAudio, TranscriptionHistory.hasRecording(transcript) {
				Button("Export audio…", action: onExportAudio)
			}
			Divider()
			Button("Delete", role: .destructive, action: onDelete)
		}
		.onDisappear {
			// Clean up any running task when view disappears
			copyTask?.cancel()
		}
	}

	@State private var showCopied = false
	@State private var copyTask: Task<Void, Error>?

	private func showCopyAnimation() {
		copyTask?.cancel()

		copyTask = Task {
			withAnimation {
				showCopied = true
			}

			try await Task.sleep(for: .seconds(1.5))

			withAnimation {
				showCopied = false
			}
		}
	}
}

#Preview {
	TranscriptView(
		transcript: Transcript(timestamp: Date(), text: "Hello, world!", audioPath: URL(fileURLWithPath: "/tmp/sample-recording.m4a"), duration: 1.0),
		isPlaying: false,
		defaultLanguage: "en",
		appearance: AppearanceSettings(),
		onPlay: {},
		onCopy: {},
		onDelete: {},
		onQuickLearn: { _ in }
	)
}

struct HistoryView: View {
	@ObserveInjection var inject
	let store: StoreOf<HistoryFeature>
	@Bindable var settingsStore: StoreOf<SettingsFeature>
	@State private var showingDeleteConfirmation = false
	@State private var search = ""
	@Shared(.hexSettings) var hexSettings: HexSettings

	/// Entries whose text contains the search (case and diacritics ignored); all without a search.
	private var filteredHistory: [Transcript] {
		let query = search.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else { return store.transcriptionHistory.history }
		return store.transcriptionHistory.history.filter {
			$0.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
		}
	}

	var body: some View {
		FlowPage("History", subtitle: "Your past dictations – only if saving is on.", symbol: "clock") {
			FlowGroup("Saving", footer: hexSettings.saveTranscriptionHistory ? nil : "When off, nothing is saved and audio is deleted right away.") {
				Toggle(isOn: Binding(
					get: { hexSettings.saveTranscriptionHistory },
					set: { settingsStore.send(.toggleSaveTranscriptionHistory($0)) }
				)) {
					FlowLabel("Save transcription history", caption: "Keeps your dictations for later.")
				}
				if hexSettings.saveTranscriptionHistory {
					FlowPicker(
						selection: Binding(
							get: { hexSettings.maxHistoryEntries ?? 0 },
							set: { settingsStore.send(.setMaxHistoryEntries($0 == 0 ? nil : $0)) }
						),
						options: [
							FlowOption(0, "Unlimited"),
							FlowOption(50, "50 entries"),
							FlowOption(100, "100 entries"),
							FlowOption(200, "200 entries"),
							FlowOption(500, "500 entries"),
							FlowOption(1000, "1000 entries"),
						]
					)
					.flowRow("Maximum entries", caption: hexSettings.maxHistoryEntries != nil ? "Oldest entries are removed automatically." : nil)
				}
			}

			// Settings stay above the list, so they are reachable without scrolling past every entry.
			FlowAdvancedSection("Advanced", subtitle: "Recordings and the text kept after post-processing") {
				FlowGroup("Recordings") {
					FlowSegmented(
						selection: Binding(
							get: { hexSettings.historyKeepsRecordings },
							set: { value in $hexSettings.withLock { $0.historyKeepsRecordings = value } }
						),
						options: [FlowOption(true, "Text and recordings"), FlowOption(false, "Text only")]
					)
					.flowRow("Keep recordings", caption: hexSettings.historyKeepsRecordings
						? "Play or export the audio of each dictation."
						: "The audio is deleted right after transcribing.")
				}
				FlowGroup("Saved text", footer: "For the history and Copy last transcript. Streaming has no post-processing.") {
					savedTextRow("Normal mode", \.normalDictation, caption: "Inserted without being read again.")
					savedTextRow("Literal mode", \.literalDictation, caption: "Without the Dictation Box.")
					savedTextRow("Dictation Box", \.dictationBox, caption: "You have read the text before inserting it.")
				}
			}

			if hexSettings.saveTranscriptionHistory {
				FlowGroup(String(localized: "Transcripts · \(store.transcriptionHistory.history.count)"), grouped: false) {
					if store.transcriptionHistory.history.isEmpty {
						FlowBlock {
							FlowEmptyState(symbol: "text.bubble", title: "No transcripts yet", message: "Your dictations will appear here.")
						}
					} else {
						HStack(spacing: 10) {
							HStack(spacing: 8) {
								Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
								TextField("Search transcripts", text: $search)
									.textFieldStyle(.plain)
							}
							.padding(.horizontal, 14)
							.padding(.vertical, 9)
							.flowCard()
							Button(role: .destructive) { showingDeleteConfirmation = true } label: {
								Label("Delete all", systemImage: "trash")
							}
							.buttonStyle(.flowDestructive)
						}
						LazyVStack(spacing: FlowMetrics.pillSpacing) {
							ForEach(filteredHistory) { transcript in
								TranscriptView(
									transcript: transcript,
									isPlaying: store.playingTranscriptID == transcript.id,
									defaultLanguage: hexSettings.outputLanguage ?? "de",
									appearance: hexSettings.appearance,
									onPlay: { store.send(.playTranscript(transcript.id)) },
									onCopy: { store.send(.copyToClipboard(transcript.text)) },
									onDelete: { store.send(.deleteTranscript(transcript.id)) },
									onQuickLearn: { entry in store.send(.quickLearnWord(entry)) },
									onExportAudio: TranscriptionHistory.hasRecording(transcript) ? { store.send(.exportAudio(transcript.id)) } : nil
								)
							}
						}
						if filteredHistory.isEmpty {
							FlowBlock {
								FlowEmptyState(symbol: "magnifyingglass", title: "No match", message: "No transcript contains this text.")
							}
						}
					}
				}
			}
		}
		.alert("Delete All Transcripts", isPresented: $showingDeleteConfirmation) {
			Button("Delete All", role: .destructive) {
				store.send(.confirmDeleteAll)
			}
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("Delete all transcripts? This cannot be undone.")
		}
		.enableInjection()
	}

	private func savedTextRow(_ title: String, _ keyPath: WritableKeyPath<HistoryTextSettings, HistoryTextChoice>, caption: String) -> some View {
		FlowSegmented(
			selection: Binding(
				get: { hexSettings.historyText[keyPath: keyPath] },
				set: { value in $hexSettings.withLock { $0.historyText[keyPath: keyPath] = value } }
			),
			options: [
				FlowOption(HistoryTextChoice.beforeAI, "Before post-processing", short: "Original"),
				FlowOption(.asInserted, "As inserted", short: "Inserted"),
			]
		)
		.flowRow(title, caption: caption)
	}
}


extension HistoryFeature {
	/// Suggested file name for "Export audio…": date and time without colons, the recording's extension.
	static func exportFileName(for transcript: Transcript) -> String {
		let stamp = transcript.timestamp.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
			.replacingOccurrences(of: ":", with: "-")
		let ext = transcript.audioPath.pathExtension.isEmpty ? "wav" : transcript.audioPath.pathExtension
		return "Dictation \(stamp).\(ext)"
	}

	/// Copies a history recording to the place the user chose; an existing file there is replaced
	/// (the save panel has already asked). The recording in the history stays.
	static func exportRecording(_ source: URL, to target: URL) throws {
		let fm = FileManager.default
		if fm.fileExists(atPath: target.path) {
			_ = try fm.replaceItemAt(target, withItemAt: try temporaryCopy(of: source))
		} else {
			try fm.copyItem(at: source, to: target)
		}
	}

	private static func temporaryCopy(of source: URL) throws -> URL {
		let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + source.pathExtension)
		try FileManager.default.copyItem(at: source, to: copy)
		return copy
	}
}
