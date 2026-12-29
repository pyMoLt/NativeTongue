import ComposableArchitecture
import HexCore
import SwiftUI

/// General: permissions, start-up, moving settings to another Mac and storage (models,
/// recordings, caches) up front; clipboard insertion and local diagnostics under Advanced.
struct SettingsView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  let microphonePermission: PermissionStatus
  let accessibilityPermission: PermissionStatus
  let inputMonitoringPermission: PermissionStatus
  var actions = Actions()

  /// What this page asks the app to do; pages and history live in other features.
  struct Actions {
    var exportSettings: () -> Void = {}
    var importSettings: () -> Void = {}
    var openModels: () -> Void = {}
    var openPostProcessing: () -> Void = {}
    var openHistory: () -> Void = {}
    var deleteHistory: (HistoryDeletionRange, HistoryDeletionKind) -> Void = { _, _ in }
    /// A dictation or file job is running; clearing caches waits until it ends.
    var isBusy = false
  }

  @State private var sizes: StorageUsage.Sizes?
  @State private var showsDeleteHistory = false
  @State private var deleteRange = HistoryDeletionRange.all
  @State private var deleteKind = HistoryDeletionKind.recordingsOnly
  @Shared(.transcriptionHistory) private var history: TranscriptionHistory

  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("General", subtitle: "Permissions, start-up, settings transfer and storage", symbol: "gearshape") {
      permissionsGroup
      startGroup
      transferGroup
      storageGroup

      FlowAdvancedSection("Advanced", subtitle: "Clipboard, insertion and local diagnostics") {
        insertGroup
        diagnosticsGroup
      }
    }
    .task { await store.send(.task).finish() }
    .task { await measure() }
    .sheet(isPresented: $showsDeleteHistory) { deleteHistorySheet }
  }

  private func measure() async {
    sizes = await Task.detached(priority: .utility) { StorageUsage.measure() }.value
  }

  // MARK: Settings transfer

  private var transferGroup: some View {
    FlowGroup("Settings") {
      FlowRow("Move to another Mac", caption: "All settings and your vocabulary in one file. Word packs: only which are active.") {
        HStack(spacing: 6) {
          Button("Export…", action: actions.exportSettings)
          Button("Import…", action: actions.importSettings)
        }
        .buttonStyle(.flowCompact)
      }
    }
  }

  // MARK: Storage

  private var storageGroup: some View {
    FlowGroup("Storage", footer: "Clearing caches keeps models, settings, vocabulary and history. A Neural Engine model takes a little longer to load once afterwards.") {
      FlowRow("Models", caption: sizes.map { String(localized: "Speech \(StorageUsage.text($0.speechModels)) · Text models \(StorageUsage.text($0.textModels))") } ?? "Measuring…".uiLocalized) {
        HStack(spacing: 6) {
          Button("Models", action: actions.openModels)
          Button("Post-Processing", action: actions.openPostProcessing)
        }
        .buttonStyle(.flowCompact)
      }
      FlowRow("History recordings", caption: sizes.map { StorageUsage.text($0.recordings) } ?? "Measuring…".uiLocalized) {
        Button("Delete history…") { showsDeleteHistory = true }
          .buttonStyle(.flowCompact)
      }
      FlowRow("Caches", caption: sizes.map { String(localized: "\(StorageUsage.text($0.caches)) · compiled Neural Engine models, network cache, temporary audio") } ?? "Measuring…".uiLocalized) {
        Button("Clear caches") {
          Task {
            await Task.detached(priority: .utility) { StorageUsage.clearCaches() }.value
            await measure()
          }
        }
        .buttonStyle(.flowCompact)
        .disabled(actions.isBusy)
        .help(actions.isBusy ? "Waits until the current dictation or file is done." : "")
      }
    }
  }

  private var deleteHistorySheet: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Delete history").flowFont(.title3, weight: .semibold)
      FlowGroup {
        FlowPicker(selection: $deleteRange, options: [
          FlowOption(HistoryDeletionRange.lastHour, "Last hour"),
          FlowOption(.lastDay, "Last day"),
          FlowOption(.last7Days, "Last 7 days"),
          FlowOption(.last30Days, "Last 30 days"),
          FlowOption(.all, "All"),
        ])
        .flowRow("Time range")
        // Wide enough for both full titles; the short forms stay unambiguous.
        FlowSegmented(selection: $deleteKind, options: [
          FlowOption(HistoryDeletionKind.recordingsOnly, "Recordings only", short: "Recordings"),
          FlowOption(.textAndRecordings, "Text and recordings", short: "Everything"),
        ], width: 290)
        .flowRow("Delete", caption: deleteKind == .recordingsOnly ? "The text stays in the history." : "Entries are removed completely.")
      }
      let count = history.deletionCount(deleteRange, deleteKind)
      Text(count == 0 ? "Nothing to delete in this range.".uiLocalized
        : deleteKind == .recordingsOnly ? String(localized: "Removes the recordings of \(count) entries. This cannot be undone.")
        : String(localized: "Removes \(count) entries. This cannot be undone."))
        .flowFont(.caption)
        .foregroundStyle(.secondary)
      HStack {
        Button("Open History", action: { showsDeleteHistory = false; actions.openHistory() })
          .buttonStyle(.flow)
        Spacer()
        Button("Cancel") { showsDeleteHistory = false }
          .buttonStyle(.flow)
          .keyboardShortcut(.cancelAction)
        Button("Delete", role: .destructive) {
          actions.deleteHistory(deleteRange, deleteKind)
          showsDeleteHistory = false
          Task { await measure() }
        }
        .buttonStyle(.flowDestructive)
        .disabled(history.deletionCount(deleteRange, deleteKind) == 0)
      }
    }
    .padding(22)
    .frame(width: 480)
    .flowThemed(settings.appearance)
  }

  // MARK: Diagnostics (Advanced)

  private var diagnosticsGroup: some View {
    FlowGroup("Diagnostics") {
      Toggle(isOn: Binding(
        get: { settings.diagnosticsEnabled },
        set: { value in store.$hexSettings.withLock { $0.diagnosticsEnabled = value } }
      )) {
        FlowLabel("Record local diagnostics", caption: "Only metrics in a local file – never text, audio or file names.")
      }
      FlowRow("Diagnostics file") {
        Button("Show in Finder") { DiagnosticsStore.revealInFinder() }
          .buttonStyle(.flowCompact)
          .disabled(!DiagnosticsStore.exists)
      }
    }
  }

  // MARK: Permissions

  private var permissionsGroup: some View {
    FlowGroup("Permissions", footer: "Needs Microphone to hear you, Accessibility to insert and Input Monitoring for the key.") {
      permissionRow("Microphone", symbol: "mic.fill", status: microphonePermission) {
        store.send(.requestMicrophone)
      }
      permissionRow("Accessibility", symbol: "accessibility", status: accessibilityPermission) {
        store.send(.requestAccessibility)
      }
      permissionRow("Input Monitoring", symbol: "keyboard", status: inputMonitoringPermission) {
        store.send(.requestInputMonitoring)
      }
    }
  }

  private func permissionRow(_ title: String, symbol: String, status: PermissionStatus, action: @escaping () -> Void) -> some View {
    FlowRow(title, systemImage: symbol) {
      switch status {
      case .granted:
        Badge(text: "Allowed", systemImage: "checkmark.circle.fill", style: .positive)
      case .denied, .notDetermined:
        Button("Allow…", action: action)
          .buttonStyle(.flowPrimary)
      }
    }
  }

  // MARK: Start

  private var startGroup: some View {
    FlowGroup("Start-up") {
      Toggle(isOn: Binding(
        get: { settings.openOnLogin },
        set: { store.send(.toggleOpenOnLogin($0)) }
      )) {
        FlowLabel("Open at login", caption: "Starts quietly in the menu bar.")
      }
      Toggle(isOn: Binding(
        get: { settings.showDockIcon },
        set: { store.send(.toggleShowDockIcon($0)) }
      )) {
        FlowLabel("Show in the Dock")
      }
    }
  }

  // MARK: Insert (Advanced)

  private var insertGroup: some View {
    FlowGroup("Inserting text") {
      Toggle(isOn: Binding(
        get: { settings.useClipboardPaste },
        set: { store.send(.setUseClipboardPaste($0)) }
      )) {
        FlowLabel("Insert via the clipboard", caption: "Fast and works everywhere; your clipboard is restored. Off: typing.")
      }
      Toggle(isOn: Binding(
        get: { settings.copyToClipboard },
        set: { value in store.$hexSettings.withLock { $0.copyToClipboard = value } }
      )) {
        FlowLabel("Keep the transcript on the clipboard", caption: "Off (default): your clipboard is restored, images and files too.")
      }
    }
  }
}
