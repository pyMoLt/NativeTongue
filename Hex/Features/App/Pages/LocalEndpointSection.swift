import HexCore
import SwiftUI

/// AI Post-Processing → Source → Server: OpenAI-compatible servers on this Mac (oMLX, LM Studio,
/// Ollama or another server). Several profiles; each remembers its model and model list.
struct LocalEndpointSection: View {
  @Binding var endpoint: LocalEndpointSettings
  /// Called after changes that affect the model choice (profile, server, model).
  let onChange: () -> Void

  @State private var name = ""
  @State private var address = ""
  @State private var key = ""
  @State private var status: Status = .idle
  @State private var confirmRemove = false

  enum Status: Equatable {
    case idle, checking
    case connected(models: Int, milliseconds: Int)
    case failed(String)
  }

  var body: some View {
    FlowGroup("Server", footer: "Only servers on this Mac are allowed. The text goes to the server and nowhere else; if the server fails, an installed app model or the original text is used. Keys stay in the settings file and are left out of exports.") {
      FlowRow("Profile", caption: "Each profile keeps its server, model and model list.") {
        HStack(spacing: 6) {
          FlowPicker(
            selection: Binding(get: { endpoint.activeProfileID }, set: selectProfile),
            options: endpoint.profiles.map { FlowOption($0.id, $0.name) },
            width: 170
          )
          Menu {
            ForEach(LocalEndpointPreset.allCases, id: \.self) { preset in
              Button(preset.displayName) { addProfile(preset) }
            }
          } label: {
            Image(systemName: "plus").frame(width: 14, height: 14)
          }
          .menuStyle(.button)
          .buttonStyle(.flowCompact)
          .fixedSize()
          .help("Add a profile")
          .accessibilityLabel("Add a profile")
          Button { confirmRemove = true } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
            .buttonStyle(.flowCompact)
            .disabled(endpoint.profiles.count < 2)
            .help("Remove this profile")
            .accessibilityLabel("Remove this profile")
        }
      }
      FlowRow("Name") {
        TextField("Profile name", text: $name)
          .textFieldStyle(.plain)
          .multilineTextAlignment(.trailing)
          .frame(minWidth: 140, idealWidth: 220, maxWidth: 240)
          .onSubmit(saveName)
      }
      FlowPicker(selection: Binding(get: { endpoint.preset }, set: choosePreset), options: LocalEndpointPreset.allCases.map {
        FlowOption($0, $0.displayName)
      })
      .flowRow("Server type")
      FlowRow("Address", caption: addressCaption) {
        TextField("http://127.0.0.1:8072", text: $address)
          .textFieldStyle(.plain)
          .multilineTextAlignment(.trailing)
          .frame(minWidth: 160, idealWidth: 240, maxWidth: 260)
          .onSubmit(saveAddress)
      }
      FlowRow("Key", caption: "Optional; only if the server asks for one.") {
        SecureField("None", text: $key)
          .textFieldStyle(.plain)
          .multilineTextAlignment(.trailing)
          .frame(minWidth: 120, idealWidth: 200, maxWidth: 220)
          .onSubmit(saveKey)
      }
      FlowRow("Model", caption: modelCaption) {
        HStack(spacing: 6) {
          FlowPicker(
            selection: Binding(get: { endpoint.model }, set: { endpoint.model = $0; onChange() }),
            options: modelOptions,
            fallbackTitle: "Choose a model",
            width: 200
          )
          Button { Task { await check() } } label: { Image(systemName: "arrow.clockwise").frame(width: 14, height: 14) }
            .buttonStyle(.flowCompact)
            .disabled(status == .checking)
            .help("Load the model list")
            .accessibilityLabel("Load the model list")
        }
      }
      FlowPicker(selection: Binding(get: { endpoint.timeoutSeconds }, set: { endpoint.timeoutSeconds = $0 }),
                 options: [10, 20, 30, 60, 120, 300].map { FlowOption($0, "\($0) s") })
        .flowRow("Time limit")
      Toggle(isOn: Binding(get: { endpoint.active.batching }, set: { endpoint.active.batching = $0 })) { FlowLabel("Batching") }
      FlowRow("Connection", caption: statusText) {
        Button("Test connection") { Task { await check() } }
          .buttonStyle(.flowCompact)
          .disabled(status == .checking)
      }
    }
    .confirmationDialog("Remove the profile “\(endpoint.active.name)”?", isPresented: $confirmRemove) {
      Button("Remove", role: .destructive) {
        endpoint.removeProfile(id: endpoint.activeProfileID)
        loadFields()
        onChange()
      }
    } message: {
      Text("Its model list and its per-model settings are no longer used.")
    }
    .onAppear(perform: loadFields)
    .onDisappear(perform: saveFields)
  }

  private var addressCaption: String {
    LoopbackAddress.url(from: address) == nil ? "Not allowed: use localhost, 127.0.0.1 or ::1." : "Address of the server on this Mac."
  }

  private var modelCaption: String {
    let known = endpoint.active.knownModels.count
    switch known {
    case 0: return "Load the model list from the server."
    case 1: return "1 model in the saved list."
    default: return String(localized: "\(known) models in the saved list.")
    }
  }

  private var modelOptions: [FlowOption<String>] {
    var names = endpoint.active.knownModels
    if !endpoint.model.isEmpty, !names.contains(endpoint.model) { names.insert(endpoint.model, at: 0) }
    return (endpoint.model.isEmpty ? [FlowOption("", "Choose a model")] : []) + names.map { FlowOption($0, $0) }
  }

  private var statusText: String {
    switch status {
    case .idle: "Checks the address and loads the model list."
    case .checking: "Checking…"
    case let .connected(count, milliseconds):
      count == 1 ? String(localized: "Connected · 1 model · \(milliseconds) ms") : String(localized: "Connected · \(count) models · \(milliseconds) ms")
    case let .failed(message): "⚠︎ " + message
    }
  }

  private func loadFields() {
    name = endpoint.active.name
    address = endpoint.address
    key = endpoint.apiKey
    status = .idle
  }

  private func saveFields() {
    saveName()
    saveAddress()
    saveKey()
  }

  private func selectProfile(_ id: String) {
    guard id != endpoint.activeProfileID else { return }
    saveFields()
    endpoint.activeProfileID = id
    loadFields()
    onChange()
  }

  private func addProfile(_ preset: LocalEndpointPreset) {
    saveFields()
    endpoint.addProfile(preset: preset)
    loadFields()
    onChange()
  }

  private func saveName() {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != endpoint.active.name else { return }
    endpoint.active.name = trimmed
  }

  private func saveKey() {
    if key != endpoint.apiKey { endpoint.apiKey = key }
  }

  private func choosePreset(_ preset: LocalEndpointPreset) {
    let usedDefault = LocalEndpointPreset.allCases.contains { $0.defaultAddress == endpoint.address }
    let usedDefaultName = LocalEndpointPreset.allCases.contains { $0.displayName == endpoint.active.name }
    endpoint.preset = preset
    // Only replace an address or name the user did not type themselves.
    if usedDefault || endpoint.address.isEmpty {
      endpoint.address = preset.defaultAddress
      address = preset.defaultAddress
    }
    if usedDefaultName {
      endpoint.active.name = preset.displayName
      name = preset.displayName
    }
    endpoint.active.knownModels = []
    status = .idle
    onChange()
  }

  private func saveAddress() {
    // Saved only when it points at this Mac; otherwise the field keeps the typed text and the caption explains.
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard LoopbackAddress.url(from: trimmed) != nil, trimmed != endpoint.address else { return }
    endpoint.address = trimmed
    onChange()
  }

  private func check() async {
    saveFields()
    status = .checking
    let profileID = endpoint.activeProfileID
    do {
      let result = try await LocalEndpointClient.test(endpoint)
      // The list belongs to the profile that was tested, even if another one was chosen meanwhile.
      if let index = endpoint.profiles.firstIndex(where: { $0.id == profileID }) {
        endpoint.profiles[index].knownModels = result.models
      }
      status = .connected(models: result.models.count, milliseconds: result.milliseconds)
      onChange()
    } catch {
      status = .failed(error.localizedDescription)
    }
  }
}
