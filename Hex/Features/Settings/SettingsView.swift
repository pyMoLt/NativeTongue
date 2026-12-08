import ComposableArchitecture
import HexCore
import SwiftUI

/// General: permissions and start-up up front; clipboard insertion details under Advanced.
struct SettingsView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  let microphonePermission: PermissionStatus
  let accessibilityPermission: PermissionStatus
  let inputMonitoringPermission: PermissionStatus

  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("General", subtitle: "Permissions, start-up and text insertion", symbol: "gearshape") {
      permissionsGroup
      startGroup

      FlowAdvancedSection("Advanced", subtitle: "Clipboard and insertion behaviour") {
        insertGroup
      }
    }
    .task { await store.send(.task).finish() }
  }

  // MARK: Permissions

  private var permissionsGroup: some View {
    FlowGroup("Permissions", footer: "NativeTongue needs Microphone to hear you, Accessibility to insert text and Input Monitoring for the global dictation key.") {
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
        FlowLabel("Insert via the clipboard", caption: "Fast and works everywhere; your previous clipboard is restored afterwards. Off: simulated typing.")
      }
      Toggle(isOn: Binding(
        get: { settings.copyToClipboard },
        set: { value in store.$hexSettings.withLock { $0.copyToClipboard = value } }
      )) {
        FlowLabel("Keep the transcript on the clipboard", caption: "Off (default): restores your previous clipboard including images and files.")
      }
    }
  }
}
