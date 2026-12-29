import ComposableArchitecture
import HexCore
import SwiftUI
import UniformTypeIdentifiers

struct FileTranscriptionView: View {
  @Bindable var store: StoreOf<FileTranscriptionFeature>
  @Environment(\.flowTheme) private var theme
  @State private var isDropTargeted = false
  @State private var customPromptJobID: FileTranscriptionFeature.Job.ID?
  @State private var customPrompt = ""
  @State private var showsMoreOptions = false
  @State private var viewMode: TranscriptViewMode = .segments
  @State private var isSearching = false
  @State private var searchQuery = ""
  @State private var currentMatch: Int?
  @State private var renamingSpeaker: Int?
  @State private var speakerDraft = ""
  @FocusState private var searchFocused: Bool
  private let playback = FilePlayback.shared

  enum TranscriptViewMode: Hashable { case segments, continuous }

  /// Widest the queue and editor grow on large windows.
  static let maxContentWidth: CGFloat = 1_120

  var body: some View {
    GeometryReader { proxy in
      // Match `FlowPage`'s leading edge at standard window widths so the Files
      // header lines up with Overview, Models and History, while keeping wide
      // windows balanced instead of pushing everything far to the right.
      let flowLeading = max(FlowMetrics.pagePadding, (proxy.size.width - FlowMetrics.contentWidth) / 2)
      let centeredWide = max(FlowMetrics.pagePadding, (proxy.size.width - Self.maxContentWidth) / 2)
      let leading = min(flowLeading, max(centeredWide, 84))
      let width = max(0, min(proxy.size.width - leading - FlowMetrics.pagePadding, Self.maxContentWidth))
      VStack(alignment: .leading, spacing: FlowMetrics.groupSpacing) {
        PageHeader(title: "Files", subtitle: "Transcribe recordings and videos on this Mac", symbol: "waveform.badge.plus")
        HStack(alignment: .top, spacing: 12) {
          // The queue column grows with the text size, so its controls never spill over.
          queue
            .frame(width: 262 * max(1, theme.textScale))
          editor
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .flowPanel()
        }
        .frame(maxHeight: .infinity)
      }
      .frame(width: width, alignment: .topLeading)
      .frame(maxHeight: .infinity, alignment: .topLeading)
      .padding(.leading, leading)
      .padding(.top, 26)
      .padding(.bottom, FlowMetrics.pagePadding)
    }
    .task { store.send(.task) }
    .fileImporter(
      isPresented: $store.isImporterPresented,
      allowedContentTypes: [.audio, .movie],
      allowsMultipleSelection: true
    ) { result in
      if case let .success(urls) = result { store.send(.addFiles(urls)) }
    }
    .sheet(isPresented: Binding(get: { customPromptJobID != nil }, set: { if !$0 { customPromptJobID = nil } })) {
      customPromptSheet
        .flowThemed(store.hexSettings.appearance)
    }
    .alert("Files", isPresented: Binding(
      get: { store.errorMessage != nil },
      set: { if !$0 { store.send(.binding(.set(\.errorMessage, nil))) } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text((store.errorMessage ?? "").uiLocalized)
    }
    .onDisappear { playback.pause() }
  }

  // MARK: Queue

  private var queue: some View {
    VStack(alignment: .leading, spacing: FlowMetrics.pillSpacing) {
      dropZone
      options
      VStack(spacing: 0) {
        HStack {
          Text("Queue").flowFont(.caption, weight: .semibold).foregroundStyle(.secondary)
          Spacer()
          Button("Clear completed") { store.send(.clearCompleted) }
            .buttonStyle(.flowQuiet)
            .controlSize(.small)
            .disabled(!store.hasCompletedJobs)
            .help("Remove finished, failed and cancelled files")
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        List(selection: Binding(get: { store.selectedJobID }, set: { store.send(.selectJob($0)) })) {
          ForEach(store.jobs) { job in
            JobRow(job: job)
              .tag(job.id)
              .contextMenu {
                if job.status.isActive || job.status == .queued {
                  Button("Cancel") { store.send(.cancelJob(job.id)) }
                } else {
                  Button("Transcribe again") { store.send(.retryJob(job.id)) }
                  Button("Remove", role: .destructive) { store.send(.removeJob(job.id)) }
                }
              }
          }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
          if store.jobs.isEmpty {
            Text("No files yet").foregroundStyle(.tertiary)
          }
        }
      }
      .padding(6)
      .frame(maxHeight: .infinity)
      .flowPanel()
    }
  }

  private var dropZone: some View {
    Button {
      store.send(.binding(.set(\.isImporterPresented, true)))
    } label: {
      VStack(spacing: 6) {
        Image(systemName: "square.and.arrow.down.on.square").flowFont(.title2)
        Text("Drop audio or video files here").flowFont(.callout, weight: .medium)
        Text("Click to choose · audio & video files")
          .flowFont(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, 14)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 14)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.panelRadius, style: .continuous), highlighted: isDropTargeted)
    .overlay(
      RoundedRectangle(cornerRadius: FlowMetrics.panelRadius - 4, style: .continuous)
        .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
        .foregroundStyle(isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.35)))
        .padding(5)
    )
    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
      Task {
        var urls: [URL] = []
        for provider in providers {
          if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
            urls.append(url)
          } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                    let url = URL(dataRepresentation: data, relativeTo: nil) {
            urls.append(url)
          }
        }
        await MainActor.run { _ = store.send(.addFiles(urls)) }
      }
      return true
    }
  }

  private static let pickerWidth: CGFloat = 132

  private var modelOptions: [FlowOption<String>] {
    [FlowOption("", "Active model")] + store.installedModels.map { FlowOption($0, Self.shortName($0)) }
  }

  private var optionsFooter: String {
    let active = Self.shortName(store.hexSettings.model(for: store.modeForFiles))
    return store.modelForFiles.isEmpty
      ? String(localized: "Applies to next files · Active: \(active)")
      : "Applies to next files"
  }

  private var options: some View {
    FlowGroup(footer: optionsFooter) {
      optionRows
    }
    // The queue column is narrow: titles wrap instead of pushing the controls out.
    .environment(\.flowTitleMinimumWidth, 70)
  }

  @ViewBuilder
  private var optionRows: some View {
    Group {
      FlowSegmented(
        selection: $store.modeForFiles,
        options: [FlowOption(DictationMode.normal, "Normal"), FlowOption(DictationMode.literal, "Literal")],
        compact: true,
        width: Self.pickerWidth
      )
      .flowRow("Mode")
      FlowPicker(selection: $store.modelForFiles, options: modelOptions, width: Self.pickerWidth)
        .flowRow("Model")
      FlowPicker(
        selection: $store.languageForFiles,
        // "App" when the full title does not fit the narrow file panel (German "App-Einstellung").
        options: FileTranscriptionFeature.FileLanguage.allCases.map { FlowOption($0, $0.title, short: $0 == .app ? "App" : nil) },
        width: Self.pickerWidth
      )
      .flowRow("Language")
      FlowRow("Separate speakers") {
        if store.isDiarizationInstalled {
          Toggle("", isOn: $store.diarizeByDefault)
            .toggleStyle(.switch)
            .controlSize(.small)
        } else if store.isInstallingDiarization {
          ProgressView(value: store.diarizationProgress).frame(width: 70)
        } else {
          Button("Install…") { store.send(.installDiarization) }
            .buttonStyle(.flowCompact)
            .help("Downloads the speaker separation models once.")
        }
      }
      if store.diarizeByDefault {
        FlowPicker(
          selection: $store.expectedSpeakers,
          options: ExpectedSpeakers.allCases.map { FlowOption($0, $0 == .automatic ? "Automatic" : String(localized: "\($0.title) speakers")) },
          width: Self.pickerWidth
        )
        .flowRow("Speakers")
      }
      Button {
        withAnimation(.smooth(duration: 0.2)) { showsMoreOptions.toggle() }
      } label: {
        HStack {
          Text("More options").flowFont(.callout)
          Spacer()
          Image(systemName: "chevron.right")
            .flowFont(.caption, weight: .semibold)
            .rotationEffect(.degrees(showsMoreOptions ? 90 : 0))
            .foregroundStyle(.secondary)
        }
        .padding(FlowMetrics.rowInsets)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      if showsMoreOptions {
        FlowPicker(
          selection: $store.profileForFiles,
          options: [FlowOption<ASRProfile?>(nil, "App setting", short: "App")] + ASRProfile.allCases.map { FlowOption(Optional($0), $0.displayName) },
          width: Self.pickerWidth
        )
        .flowRow("Vocabulary")
        FlowPicker(
          selection: $store.autoAIStyleID,
          options: [FlowOption<String?>(nil, "Off")] + store.hexSettings.postProcessing.allStyles.map { FlowOption(Optional($0.id), $0.name) },
          width: Self.pickerWidth
        )
        .flowRow("Post-process", caption: store.hexSettings.postProcessing.isAIAvailable ? nil : "Needs post-processing")
        FlowPicker(
          selection: Binding(
            get: { store.hexSettings.subtitleLayout },
            set: { layout in store.$hexSettings.withLock { $0.subtitleLayout = layout } }
          ),
          options: SubtitleLayout.presets.map { FlowOption($0, "\($0.charactersPerLine) × \($0.lines)") },
          width: Self.pickerWidth
        )
        .flowRow("Subtitle lines", caption: "Characters per line × lines, for .srt and .vtt.")
      }
    }
  }

  static func shortName(_ model: String) -> String {
    guard !model.isEmpty else { return "none".uiLocalized }
    return (try? LocalASRModelCatalog.descriptor(named: model))?.displayName.components(separatedBy: " · ").first ?? model
  }

  // MARK: Editor

  @ViewBuilder
  private var editor: some View {
    if let job = store.selectedJob {
      VStack(spacing: 0) {
        editorHeader(job)
        if isSearching, job.status == .done {
          searchBar(job)
        }
        if let ai = job.ai {
          aiPanel(job, ai)
        }
        switch job.status {
        case .done where job.segments.isEmpty:
          placeholder("No speech found", symbol: "waveform.slash")
        case .done:
          transcript(job)
          playerBar(job)
        case let .failed(message):
          placeholder(message, symbol: "exclamationmark.triangle")
        case .cancelled:
          placeholder("Cancelled", symbol: "xmark.circle")
        case .queued:
          placeholder("Waiting in queue", symbol: "clock")
        case .loading:
          progressView("Reading audio …", nil)
        case let .transcribing(fraction):
          progressView("Transcribing …", fraction)
        case .diarizing:
          progressView("Separating speakers …", nil)
        }
      }
      .task(id: job.status == .done ? job.id : nil) {
        guard job.status == .done else { return }
        await playback.load(FileTranscriptionFeature.resolvedURL(job))
      }
      .onChange(of: job.id) { _, _ in
        searchQuery = ""
        currentMatch = nil
      }
    } else {
      placeholder("Choose or drop a file", symbol: "waveform.badge.plus")
    }
  }

  private func editorHeader(_ job: FileTranscriptionFeature.Job) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(job.name).flowFont(.headline, design: .rounded).lineLimit(1).truncationMode(.middle)
          Text(Self.details(job))
            .flowFont(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        Spacer(minLength: 8)
        if job.status == .done, !job.segments.isEmpty {
          Button {
            toggleSearch()
          } label: {
            Image(systemName: "magnifyingglass")
          }
          .keyboardShortcut("f", modifiers: .command)
          .help("Search the transcript (⌘F)")
          .accessibilityLabel("Search the transcript")
        }
      }
      // Full labels while they fit; then symbols only; in a very narrow column the buttons
      // go below the view switch, so the editor never grows past the window.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) {
          viewModeSwitch(job)
          Spacer(minLength: 6)
          editorActions(job)
        }
        HStack(spacing: 6) {
          viewModeSwitch(job)
          Spacer(minLength: 6)
          editorActions(job).labelStyle(.iconOnly)
        }
        VStack(alignment: .leading, spacing: 8) {
          viewModeSwitch(job)
          HStack(spacing: 6) { editorActions(job).labelStyle(.iconOnly) }
        }
      }
    }
    .buttonStyle(.flowCompact)
    .menuStyle(.button)
    .padding(.horizontal, 18)
    .padding(.top, 16)
    .padding(.bottom, 10)
  }

  @ViewBuilder
  private func viewModeSwitch(_ job: FileTranscriptionFeature.Job) -> some View {
    if job.status == .done, !job.segments.isEmpty {
      FlowSegmented(
        selection: $viewMode,
        options: [
          FlowOption(TranscriptViewMode.segments, "Segments"),
          FlowOption(TranscriptViewMode.continuous, "Text"),
        ],
        compact: true,
        width: 144
      )
      .help("Segments with times and speakers, or continuous text")
    }
  }

  @ViewBuilder
  private func editorActions(_ job: FileTranscriptionFeature.Job) -> some View {
    if job.canSeparateSpeakers || job.isSeparatingSpeakers {
      Button {
        store.send(.separateSpeakers(job.id))
      } label: {
        if job.isSeparatingSpeakers {
          HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Speakers") }
        } else {
          Label("Speakers", systemImage: "person.2.wave.2")
        }
      }
      .disabled(job.isSeparatingSpeakers || !store.isDiarizationInstalled)
      .help(store.isDiarizationInstalled
        ? "Find speakers without transcribing again"
        : "Install speaker separation in the options on the left first")
    }
    if job.ai?.isRunning == true {
      // A second press on AI stops the running job.
      Button {
        store.send(.aiCancel(job.id))
      } label: {
        Label("Stop", systemImage: "stop.fill")
      }
      .fixedSize()
      .help("Stop post-processing")
    } else {
      Menu {
        ForEach(store.hexSettings.postProcessing.allStyles) { style in
          Button {
            store.send(.aiRun(job.id, styleID: style.id, instruction: ""))
          } label: {
            Label(style.name.uiLocalized, systemImage: style.symbol)
          }
        }
        Divider()
        Button {
          customPromptJobID = job.id
        } label: {
          Label("Own instruction…", systemImage: "pencil.and.list.clipboard")
        }
      } label: {
        Label("Post-process", systemImage: "sparkles")
      }
      .fixedSize()
      .disabled(job.segments.isEmpty)
      .help("Post-process the transcript with the local text model")
    }
    Menu {
      Section("Copy as") {
        ForEach(TranscriptExporter.Format.allCases, id: \.self) { format in
          Button(format.title.uiLocalized) { store.send(.copy(job.id, format)) }
        }
      }
      if let ai = job.ai, !ai.isRunning, !ai.text.isEmpty {
        Button("Processed (\(ai.styleName))") { store.send(.aiCopy(job.id)) }
      }
    } label: {
      Label("Copy", systemImage: "doc.on.doc")
    }
    .fixedSize()
    .help("Copy")
    .disabled(job.segments.isEmpty)
    Menu {
      ForEach(TranscriptExporter.Format.allCases, id: \.self) { format in
        Button(format.title.uiLocalized) { store.send(.export(job.id, format)) }
      }
      if let ai = job.ai, !ai.isRunning, !ai.text.isEmpty {
        Divider()
        Button("Processed (.md)") { store.send(.exportAI(job.id, markdown: true)) }
        Button("Processed (.txt)") { store.send(.exportAI(job.id, markdown: false)) }
      }
    } label: {
      Label("Export", systemImage: "square.and.arrow.up")
    }
    .fixedSize()
    .help("Export")
    .disabled(job.segments.isEmpty)
  }

  static func details(_ job: FileTranscriptionFeature.Job) -> String {
    [
      job.duration.map { TranscriptExporter.clock($0) },
      job.mode == .literal ? "Literal" : "Normal",
      shortName(job.modelID),
      job.language.map { $0 == "de" ? String(localized: "German") : $0 == "en" ? String(localized: "English") : $0.uppercased() }
        ?? String(localized: "Auto language"),
      job.profile == .general ? nil : job.profile.displayName,
      job.speakers.isEmpty ? nil : String(localized: "\(job.speakers.count) speakers"),
    ].compactMap { $0 }.joined(separator: " · ")
  }

  // MARK: Search

  private func toggleSearch() {
    isSearching.toggle()
    if isSearching {
      viewMode = .segments
      searchFocused = true
    } else {
      searchQuery = ""
      currentMatch = nil
    }
  }

  private func searchBar(_ job: FileTranscriptionFeature.Job) -> some View {
    let matches = TranscriptSearch.matches(job.segments, query: searchQuery, speakerNames: job.shownSpeakerNames)
    return HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Search transcript", text: $searchQuery)
        .textFieldStyle(.plain)
        .focused($searchFocused)
        .onSubmit { currentMatch = TranscriptSearch.step(from: currentMatch, count: matches.count, forward: true) }
        .onChange(of: searchQuery) { _, _ in currentMatch = matches.isEmpty ? nil : 0 }
      if !searchQuery.isEmpty {
        Text(matches.isEmpty ? "No matches" : "\((currentMatch ?? 0) + 1) of \(matches.count)")
          .flowFont(.caption, monospacedDigit: true)
          .foregroundStyle(.secondary)
      }
      Button {
        currentMatch = TranscriptSearch.step(from: currentMatch, count: matches.count, forward: false)
      } label: { Image(systemName: "chevron.up") }
        .disabled(matches.isEmpty)
        .accessibilityLabel("Previous match")
      Button {
        currentMatch = TranscriptSearch.step(from: currentMatch, count: matches.count, forward: true)
      } label: { Image(systemName: "chevron.down") }
        .disabled(matches.isEmpty)
        .accessibilityLabel("Next match")
      Button {
        toggleSearch()
      } label: { Image(systemName: "xmark") }
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close search")
    }
    .buttonStyle(.flowQuiet)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .flowField()
    .padding(.horizontal, 16)
    .padding(.bottom, 6)
  }

  // MARK: Transcript

  @ViewBuilder
  private func transcript(_ job: FileTranscriptionFeature.Job) -> some View {
    switch viewMode {
    case .continuous:
      ScrollView {
        Text(TranscriptExporter.plainText(job.segments, speakerNames: job.shownSpeakerNames))
          .flowFont(.body)
          .lineSpacing(4)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(20)
      }
    case .segments:
      let matches = TranscriptSearch.matches(job.segments, query: searchQuery, speakerNames: job.shownSpeakerNames)
      let focused = currentMatch.flatMap { matches.indices.contains($0) ? matches[$0] : nil }
      let playing = playback.isPlaying || playback.currentTime > 0
        ? TranscriptTimeline.segment(at: playback.currentTime, in: job.segments) : nil
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(job.segments) { segment in
              SegmentRow(
                segment: segment,
                speakerName: TranscriptExporter.speakerName(segment.speaker, names: job.shownSpeakerNames),
                speakerColor: segment.speaker.map(Self.speakerColor),
                isPlaying: playing == segment.id,
                isMatch: matches.contains(segment.id),
                isFocusedMatch: focused == segment.id,
                onPlay: { playback.play(from: segment.start) },
                onRenameSpeaker: {
                  speakerDraft = TranscriptExporter.speakerName(segment.speaker, names: job.speakerNames) ?? ""
                  renamingSpeaker = segment.speaker
                },
                renamePopover: renamingSpeaker == segment.speaker && segment.speaker != nil
                  && job.segments.first(where: { $0.speaker == segment.speaker })?.id == segment.id,
                speakerDraft: $speakerDraft,
                onCommitRename: {
                  if let speaker = segment.speaker { store.send(.renameSpeaker(job.id, speaker: speaker, name: speakerDraft)) }
                  renamingSpeaker = nil
                },
                onDismissRename: { renamingSpeaker = nil },
                onEdit: { store.send(.editSegment(job.id, segment: segment.id, text: $0)) }
              )
              .id(segment.id)
            }
          }
          .padding(20)
        }
        .onChange(of: focused) { _, target in
          guard let target else { return }
          withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(target, anchor: .center) }
        }
      }
    }
  }

  /// Calm, distinguishable speaker colours (marker dots; names stay in text colour).
  static let speakerPalette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]

  static func speakerColor(_ speaker: Int) -> Color {
    speakerPalette[((speaker % speakerPalette.count) + speakerPalette.count) % speakerPalette.count]
  }

  // MARK: Player

  private func playerBar(_ job: FileTranscriptionFeature.Job) -> some View {
    VStack(spacing: 8) {
      if playback.hasVideo, let player = playback.player, playback.url == FileTranscriptionFeature.resolvedURL(job) {
        FileVideoView(player: player)
          .frame(maxWidth: .infinity)
          .frame(height: 160)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
      HStack(spacing: 10) {
        Button {
          playback.togglePlay()
        } label: {
          Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
            .frame(width: 16)
        }
        .buttonStyle(.flowCompact)
        .disabled(playback.player == nil)
        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
        Text("\(TranscriptExporter.clock(playback.currentTime)) / \(TranscriptExporter.clock(playback.duration))")
          .flowFont(.caption, monospacedDigit: true)
          .foregroundStyle(.secondary)
          .fixedSize()
        Slider(
          value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }),
          in: 0 ... max(playback.duration, 0.1)
        )
        .controlSize(.small)
        .disabled(playback.player == nil)
        .accessibilityLabel("Playback position")
        Menu {
          ForEach(FilePlayback.rates, id: \.self) { rate in
            Button(Self.rateTitle(rate)) { playback.rate = rate }
          }
        } label: {
          Text(Self.rateTitle(playback.rate)).flowFont(.caption, monospacedDigit: true)
        }
        .menuStyle(.button)
        .buttonStyle(.flowCompact)
        .fixedSize()
        .help("Playback speed")
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(.ultraThinMaterial.opacity(0.5))
    .overlay(alignment: .top) { Divider().opacity(0.5) }
  }

  static func rateTitle(_ rate: Float) -> String {
    rate == 1 ? "1×" : rate == 2 ? "2×" : "\(rate.formatted(.number.precision(.fractionLength(1))))×"
  }

  // MARK: AI

  private func aiHeader(_ job: FileTranscriptionFeature.Job, _ ai: FileTranscriptionFeature.AIResult, symbolsOnly: Bool) -> some View {
    HStack(spacing: 8) {
      Label(ai.styleName.uiLocalized, systemImage: ai.styleSymbol)
        .flowFont(.subheadline, weight: .semibold, design: .rounded)
        .foregroundStyle(.tint)
      if ai.isRunning { ProgressView().controlSize(.small) }
      if ai.isRunning, let section = ai.section, let sections = ai.sections {
        Text(String(localized: "Section \(section) of \(sections)"))
          .flowFont(.caption)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
      Spacer()
      if ai.isRunning {
        Button("Stop") { store.send(.aiCancel(job.id)) }
          .buttonStyle(.flowCompact)
      } else {
        Button {
          store.send(.aiCopy(job.id))
        } label: {
          buttonLabel("Copy", systemImage: "doc.on.doc", symbolOnly: symbolsOnly)
        }
        .buttonStyle(.flowCompact)
        .disabled(ai.text.isEmpty)
        .help("Copy")
        Button {
          store.send(.exportAI(job.id, markdown: true))
        } label: {
          buttonLabel("Export", systemImage: "square.and.arrow.up", symbolOnly: symbolsOnly)
        }
        .buttonStyle(.flowCompact)
        .disabled(ai.text.isEmpty)
        .help("Export")
        Button {
          store.send(.aiDismiss(job.id))
        } label: {
          Image(systemName: "xmark")
        }
        .buttonStyle(.flowQuiet)
        .help("Close the processed text")
        .accessibilityLabel("Close the processed text")
      }
    }
  }

  @ViewBuilder
  private func buttonLabel(_ title: String, systemImage: String, symbolOnly: Bool) -> some View {
    if symbolOnly {
      Label(title.uiLocalized, systemImage: systemImage).labelStyle(.iconOnly)
    } else {
      Label(title.uiLocalized, systemImage: systemImage)
    }
  }

  private func aiPanel(_ job: FileTranscriptionFeature.Job, _ ai: FileTranscriptionFeature.AIResult) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      // The style name keeps its text; Copy and Export fall back to symbols in a narrow editor.
      ViewThatFits(in: .horizontal) {
        aiHeader(job, ai, symbolsOnly: false)
        aiHeader(job, ai, symbolsOnly: true)
      }
      let aiText = Text(ai.text.isEmpty ? "Working on it …" : ai.text)
        .flowFont(.callout)
        .foregroundStyle(ai.text.isEmpty ? .secondary : .primary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
      ViewThatFits(in: .vertical) {
        aiText.fixedSize(horizontal: false, vertical: true)
        ScrollView { aiText }.frame(height: 180)
      }
      if let note = ai.note {
        Text(note).flowFont(.caption).foregroundStyle(.orange)
      }
      Text("The transcript and its timings stay unchanged.")
        .flowFont(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .flowSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), highlighted: true)
    .padding(.horizontal, 14)
    .padding(.bottom, 6)
  }

  private var customPromptSheet: some View {
    VStack(alignment: .leading, spacing: 14) {
      PageHeader(title: "Own instruction", subtitle: "Tell the text model what to do with this transcript", symbol: "pencil.and.list.clipboard")
      TextEditor(text: $customPrompt)
        .flowFont(.callout)
        .scrollContentBackground(.hidden)
        .padding(10)
        .frame(minHeight: 120)
        .flowPanel()
      Text("For example “List all open questions” or “Translate into English”.")
        .flowFont(.caption)
        .foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Cancel") { customPromptJobID = nil }
          .buttonStyle(.flowQuiet)
        Button("Run") {
          if let id = customPromptJobID { store.send(.aiRun(id, styleID: "", instruction: customPrompt)) }
          customPromptJobID = nil
        }
        .buttonStyle(.flowPrimary)
        .keyboardShortcut(.defaultAction)
        .disabled(customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(24)
    .frame(width: 520)
    .background(FlowBackdrop())
  }

  private func placeholder(_ text: String, symbol: String) -> some View {
    VStack(spacing: 10) {
      Image(systemName: symbol).flowFont(.largeTitle).foregroundStyle(.tertiary)
      Text(text.uiLocalized).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(30)
  }

  private func progressView(_ title: String, _ fraction: Double?) -> some View {
    VStack(spacing: 12) {
      if let fraction {
        ProgressView(value: fraction).frame(width: 260)
        Text("\(title) \(Int(fraction * 100)) %").foregroundStyle(.secondary)
      } else {
        ProgressView()
        Text(title.uiLocalized).foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct JobRow: View {
  let job: FileTranscriptionFeature.Job

  var body: some View {
    HStack(spacing: 10) {
      statusIcon.frame(width: 18)
      VStack(alignment: .leading, spacing: 2) {
        Text(job.name).lineLimit(1).truncationMode(.middle)
        Text(detail.uiLocalized).flowFont(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder
  private var statusIcon: some View {
    switch job.status {
    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
    case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
    case .cancelled: Image(systemName: "xmark.circle").foregroundStyle(.secondary)
    case .queued: Image(systemName: "clock").foregroundStyle(.secondary)
    case .loading, .transcribing, .diarizing: ProgressView().controlSize(.small)
    }
  }

  private var detail: String {
    let duration = job.duration.map { TranscriptExporter.clock($0) } ?? "–"
    switch job.status {
    case .queued: return "\(duration) · " + String(localized: "queued")
    case let .transcribing(fraction): return "\(duration) · \(Int(fraction * 100)) %"
    case .loading: return "\(duration) · " + String(localized: "reading")
    case .diarizing: return "\(duration) · " + String(localized: "speakers")
    case .done: return "\(duration) · " + String(localized: "\(job.segments.count) segments")
    case .failed: return "\(duration) · " + String(localized: "failed")
    case .cancelled: return "\(duration) · " + String(localized: "cancelled")
    }
  }
}

private struct SegmentRow: View {
  let segment: TranscriptSegment
  let speakerName: String?
  let speakerColor: Color?
  let isPlaying: Bool
  let isMatch: Bool
  let isFocusedMatch: Bool
  let onPlay: () -> Void
  let onRenameSpeaker: () -> Void
  let renamePopover: Bool
  @Binding var speakerDraft: String
  let onCommitRename: () -> Void
  let onDismissRename: () -> Void
  let onEdit: (String) -> Void
  @State private var text: String = ""

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Button(action: onPlay) {
        HStack(spacing: 4) {
          Image(systemName: isPlaying ? "speaker.wave.2.fill" : "play.fill").flowFont(.caption2)
          Text(TranscriptExporter.clock(segment.start)).flowFont(.caption, monospacedDigit: true)
        }
        .frame(width: 64, alignment: .leading)
      }
      .buttonStyle(.borderless)
      .foregroundStyle(isPlaying ? Color.accentColor : .secondary)
      .help("Play from here")
      .accessibilityLabel("Play from \(TranscriptExporter.clock(segment.start))")
      VStack(alignment: .leading, spacing: 3) {
        if let speakerName {
          Button(action: onRenameSpeaker) {
            HStack(spacing: 5) {
              Circle().fill(speakerColor ?? .secondary).frame(width: 7, height: 7)
              Text(speakerName).flowFont(.caption, weight: .semibold)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((speakerColor ?? .secondary).opacity(0.12), in: Capsule())
          }
          .buttonStyle(.plain)
          .help("Rename this speaker")
          .accessibilityLabel("Speaker \(speakerName), rename")
          .popover(isPresented: Binding(get: { renamePopover }, set: { if !$0 { onDismissRename() } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
              Text("Rename speaker").flowFont(.headline)
              TextField("Name", text: $speakerDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit(onCommitRename)
              HStack {
                Spacer()
                Button("Cancel", action: onDismissRename).buttonStyle(.flowQuiet)
                Button("Rename", action: onCommitRename).buttonStyle(.flowPrimary).keyboardShortcut(.defaultAction)
              }
            }
            .padding(14)
          }
        }
        TextField("", text: $text, axis: .vertical)
          .textFieldStyle(.plain)
          .flowFont(.body)
          .onSubmit { onEdit(text) }
          .onChange(of: text) { _, newValue in
            if newValue != segment.text { onEdit(newValue) }
          }
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
    .background {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(isFocusedMatch ? Color.accentColor.opacity(0.18) : isMatch ? Color.yellow.opacity(0.14) : isPlaying ? Color.accentColor.opacity(0.08) : .clear)
    }
    .onAppear { text = segment.text }
    .onChange(of: segment.text) { _, newValue in
      if newValue != text { text = newValue }
    }
  }
}
