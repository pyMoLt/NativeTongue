import ComposableArchitecture
import HexCore
import SwiftUI

/// Menu bar icon: idle / literal / recording / processing.
struct MenuBarIcon: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    Image(imageName)
      .renderingMode(.template)
      .accessibilityLabel(AppBrand.name)
  }

  private var imageName: String {
    let icon = store.hexSettings.appearance.menuBarIcon
    if store.transcription.isRecording || store.transcription.isStreaming { return icon.assetName(.recording) }
    if store.transcription.isTranscribing { return icon.assetName(.processing) }
    return icon.assetName(store.hexSettings.dictationMode == .literal ? .literal : .idle)
  }
}

/// Menu bar panel ("Flow" design): status, mode pills, last transcript,
/// profile/language/model chips and quick actions on the colour field.
struct MenuPanelView: View {
  @Bindable var store: StoreOf<AppFeature>
  let openSettings: () -> Void
  var onClose: (() -> Void)? = nil

  var body: some View {
    MenuPanelContent(store: store, openSettings: openSettings, onClose: onClose)
      .flowThemed(store.hexSettings.appearance)
  }
}

private struct MenuPanelContent: View {
  @Bindable var store: StoreOf<AppFeature>
  let openSettings: () -> Void
  let onClose: (() -> Void)?
  @Shared(.transcriptionHistory) private var history: TranscriptionHistory
  @Shared(.lastTranscript) private var lastTranscript: LastTranscript? = nil
  @State private var copied = false
  @State private var isShowingQuickLearn = false
  @Namespace private var namespace
  @Environment(\.flowTheme) private var theme
  @Environment(\.dismiss) private var dismiss

  private func closeMenuPanel() {
    onClose?()
    NotificationCenter.default.post(name: .dismissMenuPanel, object: nil)
    dismiss()
  }

  private func openSettingsAndClose() {
    closeMenuPanel()
    openSettings()
  }

  private var settings: HexSettings { store.hexSettings }

  /// In-memory last insertion, else the newest history entry.
  private var latest: (text: String, date: Date, app: String?)? {
    if let lastTranscript { return (lastTranscript.text, lastTranscript.date, lastTranscript.appName) }
    if let entry = history.history.first { return (entry.text, entry.timestamp, entry.sourceAppName) }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      header
      modePills
      if settings.dictationMode == .streaming {
        FlowSegmented(
          selection: Binding(
            get: { settings.streaming.punctuationMode == .literal },
            set: { literal in store.$hexSettings.withLock { $0.streaming.punctuationMode = literal ? .literal : .automatic } }
          ),
          options: [FlowOption(false, "Streaming Normal"), FlowOption(true, "Streaming Literal")],
          compact: true,
          width: nil
        )
        .frame(maxWidth: .infinity)
      }
      lastTranscriptCard
      chips
      actions
      footer
    }
    .padding(14)
    .frame(width: 320)
    // The backdrop also fills the popover's arrow and edge, so no white rim of the system
    // popover shows around the panel.
    .background(FlowBackdrop(variant: settings.dictationMode == .literal ? 1 : settings.dictationMode == .streaming ? 2 : 0).ignoresSafeArea())
    .task {
      store.send(.refreshModelStatus)
      store.send(.refreshActivity)
    }
  }

  // MARK: Header

  private var header: some View {
    HStack(spacing: 9) {
      Image("MenuBarIdle")
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .frame(width: 15, height: 15)
        .foregroundStyle(.white)
        .frame(width: 26, height: 26)
        .background(theme.accent, in: .rect(cornerRadius: 7, style: .continuous))
      Text(AppBrand.name).flowFont(.headline)
      Spacer()
      statusPill
    }
  }

  private var statusPill: some View {
    let (text, color): (String, Color) = store.transcription.isRecording
      ? ("Recording", .red)
      : store.transcription.isTranscribing ? ("Transcribing", .orange)
      : store.modelStatus.loadedModel != nil ? ("Ready", .green) : ("Idle", .secondary)
    return HStack(spacing: 5) {
      Circle().fill(color).frame(width: 7, height: 7)
      Text(text.uiLocalized).flowFont(.caption, weight: .medium).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 4)
    .flowSurface(Capsule())
    .accessibilityElement(children: .combine)
  }

  // MARK: Mode

  private var modePills: some View {
    HStack(spacing: 3) {
      modePill(.normal, "Normal", "waveform", shortcut: "1")
      modePill(.literal, "Literal", "paragraphsign", shortcut: "2")
      modePill(.streaming, "Streaming", "dot.radiowaves.left.and.right", shortcut: "3")
    }
    .padding(3)
    .flowCard()
  }

  private func modePill(_ mode: DictationMode, _ title: String, _ symbol: String, shortcut: KeyEquivalent) -> some View {
    let selected = settings.dictationMode == mode
    return Button {
      withAnimation(theme.animation(.smooth(duration: 0.24))) { _ = store.send(.settings(.setDictationMode(mode))) }
    } label: {
      VStack(spacing: 3) {
        Image(systemName: symbol).flowFont(size: 13, weight: .semibold)
        Text(title.uiLocalized).flowFont(.caption, weight: selected ? .semibold : .regular)
      }
      .foregroundStyle(selected ? Color.white : Color.primary)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 7)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(theme.accent)
            .matchedGeometryEffect(id: "mode", in: namespace)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
    .buttonStyle(.plain)
    .keyboardShortcut(shortcut, modifiers: .command)
    .help("\(title) mode (⌘\(shortcut.character))")
    .accessibilityLabel("\(title) mode")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  // MARK: Last transcript

  private var lastTranscriptCard: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 6) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Last transcript").flowFont(.caption, weight: .semibold).foregroundStyle(.secondary)
          if let latest {
            Text(latest.date, format: .relative(presentation: .named))
              .flowFont(.caption2)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        if let latest {
          Button {
            isShowingQuickLearn = true
          } label: {
            Image(systemName: "character.book.closed")
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.flowCompact)
          .fixedSize()
          .help("Add a word from this transcript to your vocabulary")
          .accessibilityLabel("Add word to vocabulary")
          .popover(isPresented: $isShowingQuickLearn, arrowEdge: .trailing) {
            QuickLearnPopover(
              transcriptText: latest.text,
              defaultLanguage: settings.outputLanguage ?? "de",
              onSave: { entry in store.send(.quickLearnWord(entry)) },
              onDismiss: { isShowingQuickLearn = false }
            )
            .flowThemed(settings.appearance)
          }
          // The shortcut of the Copy button, shown small so it is discoverable.
          Text("⌘C")
            .flowFont(size: 10, weight: .medium, design: .rounded)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
          Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(latest.text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
          } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
              .padding(.horizontal, 2)
              .padding(.vertical, 1)
          }
          .buttonStyle(.flowCompact)
          .fixedSize()
          .keyboardShortcut("c", modifiers: .command)
          .help("Copy the last transcript (⌘C)")
        }
      }
      if let latest {
        Text(latest.text)
          .flowFont(.callout)
          .lineLimit(4)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text("Nothing dictated yet.")
          .flowFont(.callout)
          .foregroundStyle(.tertiary)
      }
    }
    .padding(12)
    .flowPanel()
  }

  // MARK: Profile · language · model

  private var loadedTextModelName: String? {
    store.activity.llm.modelID.map { id in
      (LLMModelCatalog.descriptor(id: id, settings: settings.postProcessing)?.displayName ?? id)
        .components(separatedBy: " · ").first ?? id
    }
  }

  private var chips: some View {
    let descriptor = try? LocalASRModelCatalog.descriptor(named: settings.activeModel)
    return HStack(spacing: 6) {
      Menu {
        ForEach(settings.profiles.profiles) { profile in
          Button {
            store.send(.selectManualProfile(profile.id))
          } label: {
            Label(profile.name.uiLocalized, systemImage: profile.symbol)
          }
        }
        Divider()
        Toggle("Switch by app", isOn: Binding(
          get: { settings.profiles.switchByApp },
          set: { value in store.$hexSettings.withLock { $0.profiles.switchByApp = value } }
        ))
      } label: {
        Label(settings.profiles.profile(id: settings.profiles.manualProfileID).name.uiLocalized, systemImage: settings.profiles.profile(id: settings.profiles.manualProfileID).symbol)
      }
      .help(settings.profiles.switchByApp ? "Profile for apps without their own profile" : "Profile")
      Menu {
        Button("Automatic") { store.$hexSettings.withLock { $0.outputLanguage = nil } }
        Button("German") { store.$hexSettings.withLock { $0.outputLanguage = "de" } }
        Button("English") { store.$hexSettings.withLock { $0.outputLanguage = "en" } }
      } label: {
        Text(settings.outputLanguage?.uppercased() ?? "Auto")
      }
      .help("Language")
      Spacer(minLength: 4)
      Text(descriptor?.displayName.components(separatedBy: " · ").first ?? "No model".uiLocalized)
        .flowFont(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      // The loaded text model, when post-processing runs on a model inside the app.
      if settings.postProcessing.usesAppTextModel, let textModel = loadedTextModelName {
        Label(textModel, systemImage: "sparkles")
          .labelStyle(.titleAndIcon)
          .flowFont(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .help("Text model")
      }
      if store.modelStatus.loadedModel != nil || (settings.postProcessing.usesAppTextModel && store.activity.llm.modelID != nil) {
        Button {
          store.send(.unloadAllModels)
        } label: {
          Image(systemName: "eject")
        }
        .buttonStyle(.flowQuiet)
        .keyboardShortcut("e", modifiers: .command)
        .help("Unload models (frees memory, ⌘E)")
        .accessibilityLabel("Unload models")
      }
    }
    .menuStyle(.button)
    .buttonStyle(.flowCompact)
    .fixedSize(horizontal: false, vertical: true)
  }

  // MARK: Actions

  private var actions: some View {
    HStack(spacing: 6) {
      Button {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let isSelf = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier
        closeMenuPanel()
        store.send(.dictationBox(.present(
          targetBundleID: isSelf ? nil : frontmost?.bundleIdentifier,
          targetAppName: isSelf ? nil : frontmost?.localizedName,
          mode: settings.dictationMode
        )))
      } label: {
        Label("Dictation Box", systemImage: "text.below.photo").frame(maxWidth: .infinity)
      }
      .keyboardShortcut("d", modifiers: .command)
      .help("Open Dictation Box (⌘D)")
      Button {
        store.send(.setActiveTab(.files))
        openSettingsAndClose()
      } label: {
        Label("Transcribe File", systemImage: "waveform.badge.plus").frame(maxWidth: .infinity)
      }
      .keyboardShortcut("o", modifiers: .command)
      .help("Transcribe audio or video files (⌘O)")
    }
    .buttonStyle(.flow)
  }

  /// Escape cancels a running dictation (recording, transcription and AI
  /// post-processing); it only reaches other apps while nothing is running.
  private var footer: some View {
    HStack(spacing: 6) {
      Text(store.hexSettings.stopKey.symbol)
        .flowFont(.caption2, weight: .semibold, monospaced: true)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Color.secondary.opacity(0.15), in: Capsule())
      // The word next to the key drops out first when the row gets tight (large text, German).
      ViewThatFits(in: .horizontal) {
        Text("cancels")
          .flowFont(.caption)
          .foregroundStyle(.secondary)
          .fixedSize()
        Color.clear.frame(width: 0)
      }
      .help("Esc cancels the current dictation.")
      Spacer(minLength: 4)
      Button("History") {
        store.send(.setActiveTab(.history))
        openSettingsAndClose()
      }
      .keyboardShortcut("y", modifiers: .command)
      .help("History (⌘Y)")
      Button { openSettingsAndClose() } label: {
        ViewThatFits(in: .horizontal) {
          Text("Settings").fixedSize()
          Image(systemName: "gearshape")
        }
      }
      .keyboardShortcut(",")
      .help("Settings (⌘,)")
      .accessibilityLabel("Settings")
      Button("Quit") { NSApplication.shared.terminate(nil) }
        .keyboardShortcut("q")
        .help("Quit (⌘Q)")
    }
    .buttonStyle(FlowButtonStyle(kind: .quiet, compact: true))
    .flowFont(.caption)
  }
}
