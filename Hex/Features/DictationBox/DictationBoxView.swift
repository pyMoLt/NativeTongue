import ComposableArchitecture
import HexCore
import SwiftUI

/// Dictation box content. Three styles with the same functions:
/// Standard (header, format toolbar, editor, footer), Compact (one control row,
/// formatting in "…") and Minimal (text on a plain surface, controls on hover).
struct DictationBoxView: View {
  @Bindable var store: StoreOf<DictationBoxFeature>
  let transcription: StoreOf<TranscriptionFeature>

  var body: some View {
    let appearance = store.hexSettings.appearance
    DictationBoxContent(store: store, transcription: transcription)
      .modifier(BoxScale(scale: appearance.dictationBox.clampedScale))
      .flowThemed(appearance.dictationBox.effective(app: appearance))
  }
}

/// The box's own scale on top of the app's text size (Appearance → Dictation Box).
private struct BoxScale: ViewModifier {
  let scale: Double
  @Environment(\.flowTheme) private var theme

  func body(content: Content) -> some View {
    var scaled = theme
    scaled.textScale *= scale
    return content
      .flowFont(.body)
      .environment(\.flowTheme, scaled)
      .controlSize(scaled.controlSize)
  }
}

/// Default and minimum sizes per style, before the box scale.
enum DictationBoxMetrics {
  static func defaultSize(_ style: DictationBoxStyle) -> CGSize {
    switch style {
    case .standard: CGSize(width: 640, height: 336)
    case .compact: CGSize(width: 520, height: 240)
    case .minimal: CGSize(width: 460, height: 190)
    case .tape: CGSize(width: 720, height: 410)
    }
  }

  static func minimumSize(_ style: DictationBoxStyle) -> CGSize {
    switch style {
    case .standard: CGSize(width: 440, height: 200)
    case .compact: CGSize(width: 360, height: 150)
    case .minimal: CGSize(width: 320, height: 120)
    case .tape: CGSize(width: 520, height: 250)
    }
  }
}

private struct DictationBoxContent: View {
  @Bindable var store: StoreOf<DictationBoxFeature>
  let transcription: StoreOf<TranscriptionFeature>
  @Environment(\.flowTheme) private var theme
  @State private var isHovering = false
  /// Natural height of the AI diff text (the panel never reserves more).
  @State private var diffTextHeight: CGFloat = 0

  private var look: DictationBoxAppearance { store.hexSettings.appearance.dictationBox }
  private var config: DictationBoxConfig { store.hexSettings.dictationBoxConfig }
  private var showLabels: Bool { config.buttonLabels == .iconsAndLabels }
  private var hasText: Bool { !store.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  private var dragHandle: some View {
    Capsule()
      .fill(Color.primary.opacity(0.14))
      .frame(width: 34, height: 3.5)
      .padding(.top, 5)
      .accessibilityHidden(true)
  }

  /// Smallest editor / text panel height before the middle area starts to scroll.
  private var minEditorHeight: CGFloat { 72 * look.clampedScale }

  /// Middle area between the pinned header and footer: fills the box when there
  /// is room and scrolls (instead of squeezing every part) when the box is small.
  private func scrollingBody<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    let body = content()
    return GeometryReader { geo in
      ScrollView(.vertical) {
        body
          .padding(.top, 2)
          .frame(maxWidth: .infinity)
          .frame(minHeight: geo.size.height, idealHeight: geo.size.height, alignment: .top)
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators(.automatic)
    }
  }

  var body: some View {
    let minimum = DictationBoxMetrics.minimumSize(look.style)
    Group {
      switch look.style {
      case .standard: standardLayout
      case .compact: compactLayout
      case .minimal: minimalLayout
      case .tape: tapeLayout
      }
    }
    .frame(minWidth: minimum.width * look.clampedScale, minHeight: minimum.height * look.clampedScale)
    .onHover { isHovering = $0 }
    .onChange(of: look) { _, _ in
      NotificationCenter.default.post(name: .dictationBoxLookChanged, object: nil)
    }
    .confirmationDialog(
      "Discard dictation?",
      isPresented: $store.isConfirmingDiscard,
      titleVisibility: .visible
    ) {
      Button("Discard", role: .destructive) { store.send(.discardConfirmed) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(store.wordCount) words will be lost.")
    }
  }

  // MARK: Layouts

  private var standardLayout: some View {
    VStack(spacing: 6) {
      dragHandle
      header
      if store.phase == .learning {
        learnView
      } else {
        scrollingBody {
          VStack(spacing: 8) {
            if store.isCommandMode {
              commandBar
            }
            if config.toolbar.showFormattingBar {
              toolbar
            }
            if store.isShowingDiff {
              diffPanel
            }
            editor()
              .flowPanel()
              .padding(.horizontal, 10)
              .frame(minHeight: minEditorHeight, maxHeight: .infinity)
          }
        }
        footer
      }
    }
    .background(FlowBackdrop(variant: store.mode == .literal ? 1 : 0))
  }

  /// One control row; formatting, font and output format live in "…".
  private var compactLayout: some View {
    VStack(spacing: 6) {
      dragHandle
      compactHeader
      if store.phase == .learning {
        learnView
      } else {
        scrollingBody {
          VStack(spacing: 6) {
            if store.isCommandMode {
              commandBar
            }
            if store.isShowingDiff {
              diffPanel
            }
            editor()
              .flowPanel()
              .padding(.horizontal, 8)
              .frame(minHeight: minEditorHeight, maxHeight: .infinity)
          }
        }
        HStack(spacing: 8) {
          Text(store.lastAction.isEmpty ? " " : store.lastAction)
            .flowFont(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          destinationMenu(compact: true)
          if config.toolbar.showWordCount {
            Text("\(store.wordCount) words")
              .flowFont(.caption2, monospacedDigit: true)
              .foregroundStyle(.tertiary)
          }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
      }
    }
    .background(FlowBackdrop(variant: store.mode == .literal ? 1 : 0))
  }

  private var compactHeader: some View {
    HStack(spacing: 8) {
      Image(systemName: store.mode == .literal ? "paragraphsign" : "waveform")
        .flowFont(.callout, weight: .semibold)
        .foregroundStyle(theme.accent)
        .frame(width: 26, height: 22)
        .background(theme.accent.opacity(0.14), in: Capsule())
        .help(store.mode == .literal ? "Literal" : "Normal")
      languageMenu
      statusIndicator
      Spacer(minLength: 4)
      if store.offersAI || store.isCommandMode {
        aiButton
      }
      pinButton
      moreMenu(formatting: true, fonts: true, output: true, language: false, ai: false, includePin: false)
      actionButtons(compact: true)
    }
    .padding(.horizontal, 12)
  }

  /// Text on a plain surface; controls appear on hover or once there is text.
  private var minimalLayout: some View {
    let colors = MinimalBoxColors(look)
    return VStack(spacing: 4) {
      dragHandle
      HStack(spacing: 8) {
        if transcription.isRecording {
          Circle().fill(theme.accent).frame(width: 8, height: 8).shadow(color: theme.accent.opacity(0.6), radius: 3)
            .accessibilityLabel("Recording")
        } else if transcription.isTranscribing {
          ProgressView().controlSize(.mini)
        } else if store.spellingMode {
          Image(systemName: "character.cursor.ibeam").foregroundStyle(.tint).help("Spelling mode")
        }
        Spacer(minLength: 4)
        if isHovering || store.text.length > 0 || store.isCommandMode || store.aiPhase != .idle {
          if store.aiPhase != .idle || store.isCommandMode {
            aiButton
          }
          destinationMenu(compact: true)
          moreMenu(formatting: true, fonts: true, output: true, language: true, ai: store.offersAI, includePin: true)
          actionButtons(compact: true)
        }
      }
      .frame(minHeight: 24)
      .padding(.horizontal, 12)
      if store.phase == .learning {
        learnView
      } else {
        scrollingBody {
          VStack(spacing: 4) {
            if store.isCommandMode {
              commandBar
            }
            if store.isShowingDiff {
              diffPanel
            }
            editor(textColor: colors.text)
              .padding(.horizontal, 4)
              .padding(.bottom, 6)
              .frame(minHeight: minEditorHeight, maxHeight: .infinity)
          }
        }
      }
    }
    .background(colors.background ?? Color(nsColor: .textBackgroundColor))
    .modifier(SchemeOverride(scheme: colors.scheme))
  }

  /// Standalone 4th style: Audio-Tape waveform deck, transport bar, synchronized
  /// ~30 s text around playhead (or full text editor), AI & direct full-tape insert.
  private var tapeLayout: some View {
    VStack(spacing: 6) {
      dragHandle
      tapeHeader
      if store.phase == .learning {
        learnView
      } else {
        scrollingBody {
          VStack(spacing: 8) {
            if store.isCommandMode {
              commandBar
            }
            TapeWaveformDeck(
              store: store,
              isRecording: transcription.isRecording,
              recordingLevel: transcription.meter.averagePower,
              recordingStartTime: transcription.recordingStartTime
            )
            .padding(.horizontal, 12)

            tapeTransportBar

            if store.isShowingDiff {
              diffPanel
            }

            VStack(spacing: 0) {
              tapeTextHeader
              Divider().opacity(0.45)
              if store.tape.viewMode == .aroundPlayhead {
                TapeContextTextView(store: store)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
              } else {
                editor()
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
              }
            }
            .flowPanel()
            .padding(.horizontal, 12)
            .frame(minHeight: minEditorHeight + 24 * look.clampedScale, maxHeight: .infinity)
          }
        }

        tapeFooter
      }
    }
    .background(FlowBackdrop(variant: store.mode == .literal ? 1 : 0))
  }

  private var tapeHeader: some View {
    HStack(spacing: 8) {
      Label(store.mode == .literal ? "Literal" : "Normal", systemImage: store.mode == .literal ? "paragraphsign" : "waveform")
        .flowFont(.callout, weight: .semibold)
        .labelStyle(.titleAndIcon)
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.accent.opacity(0.14), in: Capsule())
      Text(store.tape.activeModelName ?? modelName)
        .flowFont(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      languageMenu
      Spacer(minLength: 6)
      statusIndicator
      pinButton
    }
    .padding(.horizontal, 16)
  }

  private var tapeRecordModePill: some View {
    HStack(spacing: 2) {
      ForEach(TapeRecordMode.allCases, id: \.self) { mode in
        let selected = store.tape.recordMode == mode
        Button {
          store.send(.tapeSetRecordMode(mode))
        } label: {
          Text(mode.displayName)
            .flowFont(.caption2, weight: selected ? .semibold : .medium)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(mode.helpText)
      }
    }
    .padding(2)
    .background(Color.primary.opacity(0.06), in: Capsule())
    .fixedSize()
  }

  private var tapeRecordModeMenu: some View {
    Menu {
      ForEach(TapeRecordMode.allCases, id: \.self) { mode in
        Button {
          store.send(.tapeSetRecordMode(mode))
        } label: {
          if store.tape.recordMode == mode {
            Label(mode.displayName.uiLocalized, systemImage: "checkmark")
          } else {
            Text(mode.displayName)
          }
        }
        .help(mode.helpText)
      }
    } label: {
      HStack(spacing: 3) {
        Text(store.tape.recordMode.displayName)
          .flowFont(.caption2, weight: .semibold)
          .lineLimit(1)
        Image(systemName: "chevron.down")
          .flowFont(size: 8, weight: .semibold)
      }
      .foregroundStyle(theme.accent)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(theme.accent.opacity(0.14), in: Capsule())
      .fixedSize()
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(.plain)
    .fixedSize()
    .help("Recording mode at the playhead")
    .accessibilityLabel("Recording mode: \(store.tape.recordMode.displayName)")
  }

  private var tapeTransportBar: some View {
    HStack(spacing: 6) {
      // Transport controls (strictly SF Symbols)
      HStack(spacing: 2) {
        tapeIconButton("backward.end.fill", "Jump to start (⌘←)", disabled: !store.tape.hasAudio) {
          store.send(.tapeJumpStart)
        }
        tapeIconButton("gobackward.5", "Back 5 seconds (←)", disabled: !store.tape.hasAudio) {
          store.send(.tapeStep(-5))
        }
        Button {
          store.send(.tapeTogglePlay)
        } label: {
          Image(systemName: store.tape.isPlaying ? "pause.fill" : "play.fill")
            .flowFont(size: 12, weight: .semibold)
            .frame(width: 28, height: 24)
            .foregroundStyle(store.tape.isPlaying ? Color.white : (store.tape.hasAudio ? theme.accent : Color.secondary))
            .background(
              store.tape.isPlaying
                ? AnyShapeStyle(theme.accent)
                : AnyShapeStyle(theme.accent.opacity(store.tape.hasAudio ? 0.14 : 0.06)),
              in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(!store.tape.hasAudio)
        .help(store.tape.isPlaying ? "Pause (Space)" : "Play (Space)")
        .accessibilityLabel(store.tape.isPlaying ? "Pause" : "Play")

        tapeIconButton("goforward.5", "Forward 5 seconds (→)", disabled: !store.tape.hasAudio) {
          store.send(.tapeStep(5))
        }
        tapeIconButton("forward.end.fill", "Jump to end (⌘→)", disabled: !store.tape.hasAudio) {
          store.send(.tapeJumpEnd)
        }
      }

      Text("\(DictationBoxFeature.formatTapeTime(store.tape.playheadSec)) / \(DictationBoxFeature.formatTapeTime(store.tape.durationSec))")
        .flowFont(.caption, monospacedDigit: true)
        .foregroundStyle(.secondary)
        .fixedSize()
        .padding(.horizontal, 4)

      tapeIconButton(
        store.tape.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
        store.tape.isMuted ? "Unmute tape audio (M)" : "Mute tape audio (M)",
        active: store.tape.isMuted
      ) {
        store.send(.tapeToggleMute)
      }

      Spacer(minLength: 4)

      // Selection indicator OR record mode segmented pill
      if let sel = store.tape.selectionSec, store.tape.hasSelection {
        HStack(spacing: 5) {
          Image(systemName: "mic.fill")
            .flowFont(size: 10, weight: .semibold)
          ViewThatFits(in: .horizontal) {
            Text("Replace \(DictationBoxFeature.formatTapeTime(sel.lowerBound))–\(DictationBoxFeature.formatTapeTime(sel.upperBound))")
              .fixedSize()
            Text("\(DictationBoxFeature.formatTapeTime(sel.lowerBound))–\(DictationBoxFeature.formatTapeTime(sel.upperBound))")
              .fixedSize()
          }
          .flowFont(.caption, weight: .medium, monospacedDigit: true)
          .help("The marked range is replaced by the next dictation")
          Button {
            store.send(.tapeSelectRange(nil))
          } label: {
            Image(systemName: "xmark")
              .flowFont(size: 9, weight: .bold)
              .padding(3)
          }
          .buttonStyle(.plain)
          .help("Clear selection")
        }
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(theme.accent.opacity(0.14), in: Capsule())
      } else {
        // Full segmented pill when there is room, otherwise a compact menu
        // (narrow boxes must never wrap the mode names).
        ViewThatFits(in: .horizontal) {
          tapeRecordModePill
          tapeRecordModeMenu
        }
      }

      Button {
        store.send(.tapeCycleRate)
      } label: {
        Text(String(format: "%.2g×", store.tape.playbackRate))
          .flowFont(.caption, weight: .medium, monospacedDigit: true)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 3)
          .background(Color.primary.opacity(0.06), in: Capsule())
      }
      .buttonStyle(.plain)
      .help("Playback speed")

      HStack(spacing: 1) {
        // Zoom out only exists while zoomed in (saves room on narrow boxes).
        if store.tape.zoom > 1.01 {
          tapeIconButton("minus.magnifyingglass", "Zoom out") {
            store.send(.tapeSetZoom(store.tape.zoom / 1.5))
          }
        }
        tapeIconButton("plus.magnifyingglass", "Zoom in", disabled: !store.tape.hasAudio || store.tape.zoom >= 8.0) {
          store.send(.tapeSetZoom(store.tape.zoom * 1.5))
        }
      }

      tapeMoreMenu
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .flowSurface(Capsule())
    .padding(.horizontal, 12)
  }

  private func tapeIconButton(
    _ symbol: String,
    _ help: String,
    active: Bool = false,
    disabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .flowFont(size: 11.5, weight: .medium)
        .frame(width: 24, height: 22)
        .foregroundStyle(
          disabled
            ? Color.secondary.opacity(0.35)
            : (active ? Color.white : Color.primary)
        )
        .background(active ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.clear), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .help(help)
    .accessibilityLabel(help)
  }

  private var tapeMoreMenu: some View {
    Menu {
      if store.tape.hasSelection {
        Button(role: .destructive) {
          store.send(.tapeDeleteSelection)
        } label: {
          Label("Delete selection", systemImage: "trash")
        }
        Divider()
      }
      Section {
        Button {
          store.send(.tapeUndo)
        } label: {
          Label("Undo tape edit", systemImage: "arrow.uturn.backward")
        }
        .disabled(!store.tape.canUndo)

        Button {
          store.send(.tapeRedo)
        } label: {
          Label("Redo tape edit", systemImage: "arrow.uturn.forward")
        }
        .disabled(!store.tape.canRedo)
      }
      Section {
        Button {
          store.send(.tapeRetranscribe(model: nil, windowSec: nil))
        } label: {
          Label("Re-transcribe full tape", systemImage: "arrow.clockwise")
        }
        .disabled(!store.tape.hasAudio || store.tape.isRetranscribing)

        if !store.tape.installedBatchModels.isEmpty {
          Menu {
            ForEach(store.tape.installedBatchModels, id: \.self) { modelID in
              let title = (try? LocalASRModelCatalog.descriptor(named: modelID))?.displayName ?? modelID
              Button(title) {
                store.send(.tapeRetranscribe(model: modelID, windowSec: nil))
              }
            }
          } label: {
            Label("Re-transcribe with…", systemImage: "cpu")
          }
          .disabled(!store.tape.hasAudio || store.tape.isRetranscribing)
        }
      }
      if !store.snippets.isEmpty {
        Section {
          Menu {
            ForEach(store.snippets) { snippet in
              Button(snippet.trigger) { store.send(.insertSnippet(snippet)) }
            }
          } label: {
            Label("Snippets", systemImage: "text.badge.plus")
          }
        }
      }
      Section {
        Picker("Insert as", selection: outputFormatBinding) { outputFormatOptions }
        Menu("Font: \(fontTitle)") { fontItems }
        Menu("Size: \(Int(store.hexSettings.boxFontSize)) pt") { sizeItems }
      }
    } label: {
      Image(systemName: "ellipsis.circle")
        .flowFont(size: 13, weight: .medium)
        .foregroundStyle(.secondary)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("More tape actions")
    .accessibilityLabel("More tape actions")
  }

  private var tapeTextHeader: some View {
    HStack(spacing: 8) {
      HStack(spacing: 2) {
        ForEach(TapeTextViewMode.allCases, id: \.self) { mode in
          let selected = store.tape.viewMode == mode
          Button {
            store.send(.tapeSetViewMode(mode))
          } label: {
            Text(mode.displayName)
              .flowFont(.caption2, weight: selected ? .semibold : .medium)
              .foregroundStyle(selected ? Color.white : Color.secondary)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.clear), in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(2)
      .background(Color.primary.opacity(0.06), in: Capsule())

      if store.tape.viewMode == .aroundPlayhead, store.tape.hasAudio {
        Text("±15 s window · click word to seek")
          .flowFont(.caption2)
          .foregroundStyle(.tertiary)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      if store.offersAI || store.isCommandMode {
        aiButton
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
  }

  private var tapeFooter: some View {
    HStack(spacing: 8) {
      let summary: String = {
        if !store.lastAction.isEmpty { return store.lastAction }
        if store.tape.hasAudio {
          return "Full tape · \(DictationBoxFeature.formatTapeTime(store.tape.durationSec))"
        }
        return "Tape ready · audio is cleared after insert"
      }()
      Text(summary)
        .flowFont(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 4)
      if config.toolbar.showWordCount {
        Text("\(store.wordCount) words")
          .flowFont(.caption, monospacedDigit: true)
          .foregroundStyle(.tertiary)
          .fixedSize()
      }
      destinationMenu(compact: false)
      actionButtons(compact: false)
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  /// The editor with its placeholder; `textColor` only in Minimal with an own colour.
  private func editor(textColor: NSColor? = nil) -> some View {
    BoxTextEditor(store: store, displayTextColor: textColor, scale: look.clampedScale)
      .padding(4)
      .overlay(alignment: .topLeading) {
        if store.text.length == 0 {
          Text(placeholder)
            .font(Font(store.baseFont))
            .foregroundStyle(.tertiary)
            // Editor padding + text container inset + line fragment padding.
            .padding(.horizontal, 23)
            .padding(.vertical, 16)
            .allowsHitTesting(false)
        }
      }
  }

  private var placeholder: String {
    if transcription.isRecording { return "Speak …" }
    if transcription.isTranscribing { return "Transcribing …" }
    return "Press the dictation key and speak. Commands like “new paragraph” or “period” work here."
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 8) {
      Label(store.mode == .literal ? "Literal" : "Normal", systemImage: store.mode == .literal ? "paragraphsign" : "waveform")
        .flowFont(.callout, weight: .semibold)
        .labelStyle(.titleAndIcon)
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.accent.opacity(0.14), in: Capsule())
      Text(modelName)
        .flowFont(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      languageMenu
      Spacer(minLength: 6)
      statusIndicator
      if !config.toolbar.showFormattingBar {
        if store.offersAI || store.isCommandMode {
          aiButton
        }
        moreMenu(formatting: true, fonts: true, output: true, language: false, ai: false, includePin: false)
      }
      pinButton
    }
    .padding(.horizontal, 16)
  }

  private var pinButton: some View {
    Button {
      store.send(.togglePinned)
    } label: {
      Image(systemName: store.isPinned ? "pin.fill" : "pin")
        .flowFont(size: 11, weight: .semibold)
        .foregroundStyle(store.isPinned ? theme.accent : Color.secondary)
        .frame(width: 24, height: 22)
        .background(store.isPinned ? theme.accent.opacity(0.14) : Color.clear, in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(store.isPinned ? "Pinned on top — click for normal window (⌘P)" : "Normal window — click to keep on top (⌘P)")
    .accessibilityLabel(store.isPinned ? "Unpin dictation box" : "Pin dictation box on top")
  }

  private var languageMenu: some View {
    Menu {
      languageItems
    } label: {
      Text(store.language.uppercased()).flowFont(.callout, monospaced: true)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("Language of this box")
  }

  @ViewBuilder
  private var languageItems: some View {
    Button("Automatic") { store.send(.setLanguage(nil)) }
    Button("German") { store.send(.setLanguage("de")) }
    Button("English") { store.send(.setLanguage("en")) }
  }

  private var modelName: String {
    let model = transcription.hexSettings.model(for: store.mode)
    return (try? LocalASRModelCatalog.descriptor(named: model))?.displayName ?? model
  }

  @ViewBuilder
  private var statusIndicator: some View {
    if transcription.isRecording {
      HStack(spacing: 6) {
        Circle().fill(theme.accent).frame(width: 8, height: 8).shadow(color: theme.accent.opacity(0.6), radius: 3)
        LevelBars(level: transcription.meter.averagePower)
        if let start = transcription.recordingStartTime {
          TimelineView(.periodic(from: start, by: 1)) { context in
            Text(Duration.seconds(context.date.timeIntervalSince(start)).formatted(.time(pattern: .minuteSecond)))
              .flowFont(.callout, monospacedDigit: true)
          }
        }
      }
      .accessibilityLabel("Recording")
    } else if transcription.isTranscribing {
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Transcribing").flowFont(.callout).foregroundStyle(.secondary)
      }
    } else if store.spellingMode {
      Label("Spell", systemImage: "character.cursor.ibeam")
        .flowFont(.callout)
        .foregroundStyle(.tint)
    }
  }

  // MARK: Command Mode

  /// Instruction for the selection: speak it with the dictation key or type it.
  private var commandBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "wand.and.stars").foregroundStyle(theme.accent)
      TextField("Say or type what to do – “shorter”, “as a list”, “in English” …", text: $store.instruction)
        .textFieldStyle(.plain)
        .onSubmit { store.send(.commandRun) }
      Button {
        store.send(.commandRun)
      } label: {
        Label("Run", systemImage: "return")
      }
      .buttonStyle(.flowPrimary)
      .disabled(store.instruction.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .padding(.vertical, 5)
    .flowSurface(Capsule(), highlighted: true)
    .padding(.horizontal, 10)
  }

  // MARK: Toolbar

  /// Full row when it fits; otherwise font, size and output format move into
  /// "…", and at the narrowest the formatting buttons too (nothing is clipped).
  private var toolbar: some View {
    let showFonts = config.toolbar.showFontControls
    let showSpell = config.toolbar.showSpellingButton
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 6) {
        if showFonts {
          fontMenus
          separator
        }
        formattingButtons(includeSpelling: showSpell)
        if config.toolbar.showSnippetsButton, !store.snippets.isEmpty { snippetsMenu }
        if store.offersAI || store.isCommandMode { aiButton }
        Spacer(minLength: 6)
        if !showFonts || !showSpell {
          moreMenu(formatting: false, fonts: !showFonts, output: false, language: false, ai: false, includePin: false)
        }
        outputFormatPicker
      }
      HStack(spacing: 6) {
        formattingButtons(includeSpelling: showSpell)
        if config.toolbar.showSnippetsButton, !store.snippets.isEmpty { snippetsMenu }
        if store.offersAI || store.isCommandMode { aiButton }
        Spacer(minLength: 6)
        moreMenu(formatting: false, fonts: true, output: true, language: false, ai: false, includePin: false)
      }
      HStack(spacing: 6) {
        toolButton("bold", "Bold") { store.send(.toggleBold) }
        toolButton("italic", "Italic") { store.send(.toggleItalic) }
        toolButton("list.bullet", "Bullets") { store.send(.toggleBullets) }
        if store.offersAI || store.isCommandMode { aiButton }
        Spacer(minLength: 6)
        moreMenu(formatting: true, fonts: true, output: true, language: false, ai: false, includePin: false)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .flowSurface(Capsule())
    .padding(.horizontal, 10)
    .controlSize(.small)
  }

  private var separator: some View {
    Capsule().fill(Color.secondary.opacity(0.25)).frame(width: 1, height: 16)
  }

  @ViewBuilder
  private var fontMenus: some View {
    Menu {
      fontItems
    } label: {
      Text(fontTitle).flowFont(.callout)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("Font")

    Menu {
      sizeItems
    } label: {
      Text("\(Int(store.hexSettings.boxFontSize)) pt").flowFont(.callout, monospacedDigit: true)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("Font size")
  }

  private var fontTitle: String {
    BoxTextStyle.fontChoices.first { $0.name == store.hexSettings.boxFontName }?.title ?? store.hexSettings.boxFontName
  }

  @ViewBuilder
  private var fontItems: some View {
    ForEach(BoxTextStyle.fontChoices, id: \.name) { choice in
      Button(choice.title) { store.send(.setFont(choice.name)) }
    }
  }

  @ViewBuilder
  private var sizeItems: some View {
    ForEach([11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28], id: \.self) { size in
      Button("\(size) pt") { store.send(.setFontSize(Double(size))) }
    }
  }

  @ViewBuilder
  private func formattingButtons(includeSpelling: Bool) -> some View {
    toolButton("bold", "Bold") { store.send(.toggleBold) }
    toolButton("italic", "Italic") { store.send(.toggleItalic) }
    toolButton("textformat.size.larger", "Heading") { store.send(.toggleHeading) }
    toolButton("list.bullet", "Bullets") { store.send(.toggleBullets) }
    toolButton("quote.opening", "Wrap selection in quotes") { store.send(.quoteSelection) }
    toolButton("textformat", "Toggle case") { store.send(.cycleCase) }
    if includeSpelling {
      if showLabels {
        Button {
          store.send(.toggleSpellingMode)
        } label: {
          Label("Spell", systemImage: "character.cursor.ibeam")
            .flowFont(.caption, weight: .medium)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(store.spellingMode ? Color.white : Color.primary)
            .background(store.spellingMode ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.primary.opacity(0.06)), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Spelling mode: next dictation as letters")
      } else {
        toolButton("character.cursor.ibeam", "Spelling mode: next dictation as letters", active: store.spellingMode) {
          store.send(.toggleSpellingMode)
        }
      }
    }
  }

  private var outputFormatBinding: Binding<OutputFormat> {
    Binding(get: { store.hexSettings.boxOutputFormat }, set: { store.send(.setFormat($0)) })
  }

  private var outputFormatPicker: some View {
    Picker("Format", selection: outputFormatBinding) {
      outputFormatOptions
    }
    .labelsHidden()
    .fixedSize()
    .help("What gets inserted")
  }

  @ViewBuilder
  private var outputFormatOptions: some View {
    Text("Rich Text").tag(OutputFormat.richText)
    Text("Markdown").tag(OutputFormat.markdown)
    Text("Plain text").tag(OutputFormat.plainText)
  }

  /// Everything a style does not show directly; the same actions as the buttons.
  private func moreMenu(formatting: Bool, fonts: Bool, output: Bool, language: Bool, ai: Bool, includePin: Bool) -> some View {
    Menu {
      if includePin {
        Button {
          store.send(.togglePinned)
        } label: {
          Label(store.isPinned ? "Normal window (unpin)" : "Keep on top (pin)", systemImage: store.isPinned ? "pin.slash" : "pin")
        }
      }
      if language {
        Menu("Language") { languageItems }
      }
      if formatting {
        Section {
          Button("Bold") { store.send(.toggleBold) }
          Button("Italic") { store.send(.toggleItalic) }
          Button("Heading") { store.send(.toggleHeading) }
          Button("Bullets") { store.send(.toggleBullets) }
          Button("Wrap selection in quotes") { store.send(.quoteSelection) }
          Button("Toggle case") { store.send(.cycleCase) }
          Toggle("Spelling mode (next dictation as letters)", isOn: Binding(
            get: { store.spellingMode },
            set: { _ in store.send(.toggleSpellingMode) }
          ))
        }
      }
      if fonts {
        Section {
          Menu("Font: \(fontTitle)") { fontItems }
          Menu("Size: \(Int(store.hexSettings.boxFontSize)) pt") { sizeItems }
        }
      }
      if ai, store.aiPhase == .idle {
        Menu("AI") {
          ForEach(store.hexSettings.postProcessing.allStyles) { style in
            Button {
              store.send(.aiTapped(style.id))
            } label: {
              Label(style.name.uiLocalized, systemImage: style.symbol)
            }
          }
        }
      }
      if output {
        Picker("Insert as", selection: outputFormatBinding) { outputFormatOptions }
      }
      if !store.snippets.isEmpty {
        Section {
          Menu {
            ForEach(store.snippets) { snippet in
              Button(snippet.trigger) { store.send(.insertSnippet(snippet)) }
            }
          } label: {
            Label("Snippets", systemImage: "text.badge.plus")
          }
        }
      }
      if !store.snapshots.isEmpty || !store.redoSnapshots.isEmpty {
        Section {
          Button("Undo") { store.send(.undoSnapshot) }
            .disabled(store.snapshots.isEmpty)
          Button("Redo") { store.send(.redoSnapshot) }
            .disabled(store.redoSnapshots.isEmpty)
        }
      }
    } label: {
      Image(systemName: "ellipsis.circle")
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("More")
    .accessibilityLabel("More box functions")
  }

  private var snippetsMenu: some View {
    Menu {
      ForEach(store.snippets) { snippet in
        Button(snippet.trigger) {
          store.send(.insertSnippet(snippet))
        }
      }
    } label: {
      if showLabels {
        Label("Snippets", systemImage: "text.badge.plus")
          .flowFont(.caption, weight: .medium)
      } else {
        Image(systemName: "text.badge.plus")
          .flowFont(size: 12, weight: .medium)
          .frame(width: 24, height: 22)
      }
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("Insert a text snippet")
    .accessibilityLabel("Insert text snippet")
  }

  /// Target selector pill: Origin app, most recent frontmost app, or any open app.
  private func destinationMenu(compact: Bool) -> some View {
    let iconName: String = switch store.destination {
    case .origin: "arrow.uturn.left"
    case .frontmost: "arrow.up.forward.app"
    case .app: "macwindow"
    }
    return Menu {
      if let origin = store.originApp {
        Button {
          store.send(.setDestination(.origin))
        } label: {
          let label = "Original: \(origin.name)"
          if store.destination == .origin {
            Label(label.uiLocalized, systemImage: "checkmark")
          } else {
            Label(label.uiLocalized, systemImage: "arrow.uturn.left")
          }
        }
      }
      if let front = store.frontmostApp, store.hasDistinctFrontmostApp {
        Button {
          store.send(.setDestination(.frontmost))
        } label: {
          let label = "Active: \(front.name)"
          if store.destination == .frontmost {
            Label(label.uiLocalized, systemImage: "checkmark")
          } else {
            Label(label.uiLocalized, systemImage: "arrow.up.forward.app")
          }
        }
      }
      let openApps = DictationTargetTracker.shared.runningExternalApps()
      if !openApps.isEmpty {
        Divider()
        Menu("Other open app") {
          ForEach(openApps) { app in
            Button(app.name) {
              store.send(.setDestination(.app(app)))
            }
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: iconName)
          .flowFont(size: compact ? 10 : 11, weight: .semibold)
        Text(store.destinationShortName)
          .flowFont(compact ? .caption2 : .caption, weight: .medium)
          .lineLimit(1)
      }
      .foregroundStyle(.secondary)
      .padding(.horizontal, compact ? 6 : 8)
      .padding(.vertical, compact ? 3 : 4)
      .background(Color.primary.opacity(0.06), in: Capsule())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("Insert target: \(store.destinationShortName) (⌘T to switch Original / Active)")
    .accessibilityLabel("Insert target: \(store.destinationShortName)")
  }

  private func copyButton(compact: Bool) -> some View {
    Button {
      store.send(.copyTapped)
    } label: {
      if showLabels && !compact {
        Label("Copy", systemImage: "doc.on.doc")
          .flowFont(.callout, weight: .medium)
      } else {
        Image(systemName: "doc.on.doc")
          .flowFont(.callout, weight: .medium)
          .frame(width: compact ? 22 : 24, height: compact ? 18 : 20)
      }
    }
    .buttonStyle(.flow)
    .fixedSize()
    .help(config.copyClosesBox ? "Copy to clipboard and close (⌘⇧C)" : "Copy to clipboard (⌘⇧C)")
    .accessibilityLabel("Copy to clipboard")
    .disabled(!hasText)
  }

  /// Copy, Discard (✕) and Insert (✓) controls.
  private func actionButtons(compact: Bool) -> some View {
    HStack(spacing: 6) {
      copyButton(compact: compact)

      Button {
        store.send(.discardTapped)
      } label: {
        Image(systemName: "xmark")
          .flowFont(.body, weight: .semibold)
          .frame(width: compact ? 22 : 24, height: compact ? 18 : 20)
      }
      .buttonStyle(.flow)
      .help("Discard")
      .accessibilityLabel("Discard")

      Button {
        store.send(.confirmTapped)
      } label: {
        if showLabels && !compact {
          Label("Insert", systemImage: "checkmark")
            .flowFont(.callout, weight: .semibold)
        } else {
          Image(systemName: "checkmark")
            .flowFont(.body, weight: .semibold)
            .frame(width: compact ? 30 : 34, height: compact ? 18 : 20)
        }
      }
      .buttonStyle(.flowPrimary)
      .fixedSize()
      .help("Insert into \(store.destinationShortName)\(confirmHintSuffix)")
      .accessibilityLabel("Insert")
      .disabled(!hasText)
    }
  }

  private var confirmHintSuffix: String {
    switch config.confirmKey {
    case .commandReturn: " (⌘↩)"
    case .returnKey: " (↩)"
    case .buttonOnly: ""
    }
  }

  // MARK: AI

  /// AI post-processing control (SF Symbol `sparkles`; turns into `arrow.left.arrow.right` diff toggle).
  @ViewBuilder
  private var aiButton: some View {
    switch store.aiPhase {
    case .idle:
      Menu {
        ForEach(store.hexSettings.postProcessing.allStyles) { style in
          Button {
            store.send(.aiTapped(style.id))
          } label: {
            Label(style.name.uiLocalized, systemImage: style.symbol)
          }
        }
      } label: {
        if showLabels {
          Label(store.targetSettings.postProcessing.boxStyle.name.uiLocalized, systemImage: "sparkles")
            .flowFont(.caption, weight: .medium)
        } else {
          Image(systemName: "sparkles")
        }
      } primaryAction: {
        store.send(.aiTapped(store.targetSettings.postProcessing.boxStyleID))
      }
      .menuStyle(.button)
      .buttonStyle(.flowCompact)
      .fixedSize()
      .help("AI: \(store.targetSettings.postProcessing.boxStyle.name) (click or ⌘⇧A) or choose a style")
      .accessibilityLabel("AI post-processing")
    case .running:
      Button {
        store.send(.aiCancelTapped)
      } label: {
        HStack(spacing: 4) {
          ProgressView().controlSize(.mini)
          if showLabels {
            Text("Cancel").flowFont(.caption, weight: .medium)
          } else {
            Image(systemName: "xmark")
          }
        }
        .frame(height: 16)
      }
      .buttonStyle(.flowCompact)
      .fixedSize()
      .help("Cancel AI post-processing")
      .accessibilityLabel("Cancel AI post-processing")
    case .done:
      Button {
        store.send(.diffToggled)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "arrow.left.arrow.right")
          if showLabels {
            Text("Changes").flowFont(.caption, weight: .medium)
          }
          if !store.aiIssues.isEmpty {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          }
        }
        .frame(height: 16)
      }
      .buttonStyle(FlowButtonStyle(kind: store.isShowingDiff ? .primary : .secondary, compact: true))
      .fixedSize()
      .help("Show what the AI changed")
      .accessibilityLabel("Show AI changes")
    }
  }

  /// AI changes: as tall as the diff needs (one line stays one line) and
  /// scrolling only beyond a few lines; restore sits in the slim title row.
  private var diffPanel: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Label("AI changes", systemImage: "arrow.left.arrow.right")
          .flowFont(.caption, weight: .semibold)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .fixedSize()
        if let issue = store.aiIssues.first {
          Label(issue.explanation.uiLocalized, systemImage: "exclamationmark.triangle.fill")
            .flowFont(.caption)
            .foregroundStyle(.orange)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(issue.explanation)
        }
        Spacer(minLength: 4)
        Button {
          store.send(.aiRevertTapped)
        } label: {
          Label("Restore original", systemImage: "arrow.uturn.backward")
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
        }
        .buttonStyle(.flowQuiet)
        .fixedSize()
        .help("Restore the text from before the AI run")
      }
      ScrollView {
        diffTextView
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { diffTextHeight = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(max(diffTextHeight, 14), 88 * look.clampedScale))
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.panelRadius, style: .continuous), highlighted: true)
    .padding(.horizontal, 10)
  }

  private var diffTextView: some View {
    Text(diffText)
      .flowFont(.callout)
      .textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
  }

  private var diffText: AttributedString {
    var result = AttributedString()
    for segment in WordDiff.diff(store.aiOriginalText, store.aiResultText) {
      var part = AttributedString(segment.text + " ")
      switch segment.kind {
      case .same:
        part.foregroundColor = .secondary
      case .removed:
        part.foregroundColor = .red
        part.strikethroughStyle = .single
      case .added:
        part.foregroundColor = .green
        part.backgroundColor = .green.opacity(0.12)
      }
      result += part
    }
    return result
  }

  private func toolButton(_ symbol: String, _ help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .flowFont(size: 12, weight: .medium)
        .frame(width: 26, height: 24)
        .foregroundStyle(active ? Color.white : Color.primary)
        .background(active ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.clear), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
  }

  // MARK: Footer

  private var footer: some View {
    HStack(spacing: 8) {
      Text(store.lastAction.isEmpty ? " " : store.lastAction)
        .flowFont(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 4)
      if config.toolbar.showWordCount {
        Text("\(store.wordCount) words")
          .flowFont(.caption, monospacedDigit: true)
          .foregroundStyle(.tertiary)
          .fixedSize()
      }
      destinationMenu(compact: false)
      actionButtons(compact: false)
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  // MARK: Learning

  private var learnView: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(store.learnCandidates.count == 1 ? "Always replace?" : "Always replace these \(store.learnCandidates.count)?")
        .flowFont(.headline)
      Text("You corrected this by hand before. Ticked pairs are replaced from now on; unticked ones are not suggested again.")
        .flowFont(.caption)
        .foregroundStyle(.secondary)
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          ForEach($store.learnCandidates) { $candidate in
            Toggle(isOn: $candidate.isSelected) {
              HStack(spacing: 6) {
                Text(candidate.original.isEmpty ? "(neu)" : candidate.original).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").flowFont(.caption).foregroundStyle(.tertiary)
                Text(candidate.replacement).fontWeight(.medium)
              }
            }
            .toggleStyle(.checkbox)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack {
        Spacer()
        Button("Not now") { store.send(.learnSkipped) }
          .buttonStyle(.flow)
        Button("Add") { store.send(.learnConfirmed) }
          .buttonStyle(.flowPrimary)
          .disabled(!store.learnCandidates.contains(where: \.isSelected))
      }
    }
    .padding(16)
    .frame(maxHeight: .infinity, alignment: .top)
  }
}

/// Five animated level bars (mint) for the recording indicator. The meter is
/// linear RMS (speech ≈ 0.01–0.1), so it is mapped logarithmically:
/// −55 dBFS → empty, −15 dBFS → full.
struct LevelBars: View {
  let level: Double

  static func normalized(_ level: Double) -> Double {
    let db = 20 * log10(max(level, 0.000_01))
    return min(max((db + 55) / 40, 0), 1)
  }

  var body: some View {
    let value = Self.normalized(level)
    HStack(spacing: 2) {
      ForEach(0 ..< 5, id: \.self) { index in
        // Middle bars react most, outer bars less – reads like a voice level.
        let weight = [0.55, 0.85, 1.0, 0.85, 0.55][index]
        let height = 4 + 12 * value * weight
        Capsule()
          .fill(value * weight > 0.08 ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.3)))
          .frame(width: 3, height: height)
      }
    }
    .frame(height: 16)
    .animation(.easeOut(duration: 0.1), value: value)
  }
}

/// Minimal style colours from Appearance → Dictation Box ("#RRGGBB"; empty = theme).
struct MinimalBoxColors {
  let background: Color?
  let text: NSColor?
  /// Light or dark controls to match an own background colour.
  let scheme: ColorScheme?

  init(_ look: DictationBoxAppearance) {
    let background = NSColor(boxHex: look.minimalBackground)
    self.background = background.map(Color.init(nsColor:))
    text = NSColor(boxHex: look.minimalText)
    scheme = background.map { $0.boxLuminance < 0.5 ? .dark : .light }
  }
}

extension NSColor {
  /// "#RRGGBB" → colour; nil for an empty or invalid value.
  convenience init?(boxHex: String) {
    var hex = boxHex.trimmingCharacters(in: .whitespaces)
    if hex.hasPrefix("#") { hex.removeFirst() }
    guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
    self.init(
      srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
      green: CGFloat((value >> 8) & 0xFF) / 255,
      blue: CGFloat(value & 0xFF) / 255,
      alpha: 1
    )
  }

  var boxHex: String {
    guard let rgb = usingColorSpace(.sRGB) else { return "" }
    return String(format: "#%02X%02X%02X", Int(round(rgb.redComponent * 255)), Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
  }

  var boxLuminance: CGFloat {
    guard let rgb = usingColorSpace(.sRGB) else { return 1 }
    return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
  }
}

extension Notification.Name {
  /// Style, scale or opacity of the dictation box changed (panel size limits, opacity).
  static let dictationBoxLookChanged = Notification.Name("LocalASR.dictationBoxLookChanged")
}

/// Light or dark controls only when the Minimal style has its own background colour.
private struct SchemeOverride: ViewModifier {
  let scheme: ColorScheme?

  func body(content: Content) -> some View {
    if let scheme { content.environment(\.colorScheme, scheme) } else { content }
  }
}

extension AppearanceColorScheme {
  /// Window appearance for the box's own light/dark mode; `.system` reads macOS itself
  /// (the app may force its own mode on `NSApp`).
  @MainActor
  var boxWindowAppearance: NSAppearance? {
    switch self {
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    case .system:
      NSAppearance(named: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .darkAqua : .aqua)
    }
  }
}
