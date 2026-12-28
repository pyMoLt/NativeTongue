import ComposableArchitecture
import HexCore
import SwiftUI

/// First-launch sheet: welcome → permissions → model → word packs → test dictation.
struct OnboardingView: View {
  @Bindable var store: StoreOf<AppFeature>
  @Environment(\.flowTheme) private var theme
  @State private var step: Int
  @State private var isImporterPresented = false

  init(store: StoreOf<AppFeature>, step: Int = 0) {
    self.store = store
    _step = State(initialValue: step)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        ForEach(0 ..< 5, id: \.self) { index in
          Capsule()
            .fill(index <= step ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.secondary.opacity(0.2)))
            .frame(height: 4)
        }
      }
      .padding([.horizontal, .top], 24)

      Group {
        switch step {
        case 0: welcome
        case 1: permissions
        case 2: model
        case 3: packs
        default: tryIt
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(24)

      HStack {
        if step > 0 {
          Button("Back") { withAnimation(theme.animation()) { step -= 1 } }.buttonStyle(.flow)
        }
        Spacer()
        Button("Skip") { store.send(.finishOnboarding) }
          .buttonStyle(.flowQuiet)
        Button(step == 4 ? "Done" : "Continue") {
          if step == 4 { store.send(.finishOnboarding) } else { withAnimation(theme.animation()) { step += 1 } }
        }
        .buttonStyle(.flowPrimary)
        .keyboardShortcut(.defaultAction)
      }
      .padding(20)
    }
    .frame(width: 640, height: 500)
    .background(FlowBackdrop(variant: step))
    .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.json], allowsMultipleSelection: true) { result in
      if case let .success(urls) = result { store.send(.lexicon(.importPacks(urls))) }
    }
  }

  private func title(_ text: String, _ subtitle: String, symbol: String) -> some View {
    HStack(spacing: 14) {
      FlowOrb(symbol: symbol, size: 42)
      VStack(alignment: .leading, spacing: 3) {
        Text(text.uiLocalized).flowFont(size: 22, weight: .semibold)
        Text(subtitle.uiLocalized).foregroundStyle(.secondary)
      }
    }
    .padding(.bottom, 16)
  }

  private var welcome: some View {
    VStack(alignment: .leading, spacing: 12) {
      title("Welcome to \(AppBrand.name)", "Private dictation in German and English – entirely on this Mac.", symbol: "paragraphsign")
      bullet("lock.shield", "No cloud: everything stays on your Mac.")
      bullet("waveform", "Normal: natural text for chats and AI agents.")
      bullet("paragraphsign", "Literal: spoken punctuation only, with a box.")
      bullet("character.book.closed", "Domain terms, e.g. medicine or technology, are corrected.")
    }
  }

  private var permissions: some View {
    VStack(alignment: .leading, spacing: 12) {
      title("Permissions", "Three permissions let you dictate into any app.", symbol: "hand.raised")
      permissionRow("Microphone", "to record", store.microphonePermission) { store.send(.settings(.requestMicrophone)) }
      permissionRow("Accessibility", "to insert text into other apps", store.accessibilityPermission) { store.send(.settings(.requestAccessibility)) }
      permissionRow("Input Monitoring", "for the global dictation key", store.inputMonitoringPermission) { store.send(.settings(.requestInputMonitoring)) }
    }
  }

  /// The models offered at the start: one is enough, more are under Models.
  private static let startModels: [(name: String, title: String, detail: String)] = [
    ("parakeet-ultra-coreml", "Parakeet Ultra", "Very fast on the Neural Engine · German, English and more"),
    ("cohere-transcribe-2-8bit-mlx", "Cohere Transcribe 2", "Most accurate · German, English and more"),
    ("whisper-large-v3-turbo-8bit-mlx", "Whisper Large v3 Turbo", "Reliable punctuation · many languages"),
    ("apple-speechanalyzer-dictation", "Apple speech recognition", "German and English · built into macOS, no large download"),
  ]

  private var model: some View {
    VStack(alignment: .leading, spacing: 10) {
      title("Choose a model", "One is enough to start.", symbol: "cpu")
      FlowGroup {
        ForEach(Self.startModels, id: \.name) { entry in
          modelChoice(entry.name, title: entry.title, detail: entry.detail)
        }
      }
      Text("More models under Models. Nothing downloads unless you choose it.")
        .flowFont(.callout)
        .foregroundStyle(.secondary)
    }
  }

  private func modelChoice(_ name: String, title: String, detail: String) -> some View {
    let download = store.settings.modelDownload
    let installed = download.availableModels.first { $0.name == name }?.isDownloaded ?? false
    let downloading = download.downloadingModelName == name
    let size = (try? LocalASRModelCatalog.descriptor(named: name))?.storageSize
    let caption = size.map { $0 == "system-managed" ? detail.uiLocalized : "\(detail.uiLocalized) · \($0)" } ?? detail.uiLocalized
    return FlowRow(title, caption: caption) {
      if installed, store.hexSettings.selectedModel == name {
        Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
      } else if downloading {
        ProgressView(value: download.downloadProgress).frame(width: 110)
      } else {
        Button {
          store.send(.settings(.modelDownload(.selectModel(name))))
          if !installed { store.send(.settings(.modelDownload(.downloadModel(name)))) }
        } label: {
          if installed { Text("Use") } else { Label("Install", systemImage: "arrow.down.circle") }
        }
        .buttonStyle(.flowCompact)
        .disabled(download.downloadingModelName != nil)
      }
    }
  }

  private var packs: some View {
    VStack(alignment: .leading, spacing: 12) {
      title("Word packs (optional)", "Word lists, e.g. medicine or technology.", symbol: "character.book.closed")
      Text("Import word pack files. They stay on this Mac.")
        .foregroundStyle(.secondary)
      Button {
        isImporterPresented = true
      } label: {
        Label("Import word packs…", systemImage: "square.and.arrow.down")
      }
      .buttonStyle(.flow)
      if !store.lexicon.packs.isEmpty {
        ForEach(store.lexicon.packs) { pack in
          Label("\(LexiconView.packName(pack.id)) · \(pack.entryCount.formatted()) terms", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
        }
      }
    }
  }

  private var tryIt: some View {
    VStack(alignment: .leading, spacing: 12) {
      title("Try it", "Hold the dictation key (\(DictationHomeView.describe(store.hexSettings.hotkey))) and say:", symbol: "mic")
      Text("“This is a first test period\n[short pause] new paragraph [short pause]\nIt works period”")
        .flowFont(.title3, design: .serif)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flowPanel()
      Text("Literal opens the box. Hover a word for suggestions.")
        .foregroundStyle(.secondary)
      Label("Esc cancels the dictation; nothing is inserted.", systemImage: "escape")
        .foregroundStyle(.secondary)
      Button("Switch to Literal mode") { store.send(.settings(.setDictationMode(.literal))) }
        .buttonStyle(.flow)
        .disabled(store.hexSettings.dictationMode == .literal)
    }
  }

  private func bullet(_ symbol: String, _ text: String) -> some View {
    Label {
      Text(text.uiLocalized)
    } icon: {
      Image(systemName: symbol).foregroundStyle(.tint)
    }
    .flowFont(.body)
  }

  private func permissionRow(_ title: String, _ reason: String, _ status: PermissionStatus, request: @escaping () -> Void) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(title.uiLocalized).flowFont(.headline)
        Text(reason).flowFont(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      if status == .granted {
        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
      } else {
        Button("Allow", action: request).buttonStyle(.flowPrimary)
      }
    }
    .padding(FlowMetrics.rowInsets)
    .frame(minHeight: FlowMetrics.rowMinHeight)
    .flowPill()
  }
}
