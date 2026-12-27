import HexCore
import SwiftUI

/// AI Post-Processing → External endpoint: an OpenAI-compatible server on this Mac
/// (oMLX, LM Studio, Ollama or another server). Collapsed by default.
struct LocalEndpointSection: View {
  @Binding var endpoint: LocalEndpointSettings
  /// Called after changes that add or remove the "Local server" model choice.
  let onChange: () -> Void
  var initiallyExpanded = false

  @State private var address = ""
  @State private var key = ""
  @State private var serverModels: [String] = []
  @State private var status: Status = .idle

  enum Status: Equatable {
    case idle, checking
    case connected(Int)
    case failed(String)
  }

  var body: some View {
    FlowAdvancedSection("External endpoint", subtitle: "Local servers on this Mac", initiallyExpanded: initiallyExpanded) {
      FlowGroup(footer: "Only servers on this Mac are allowed. Dictation text goes to the server and nowhere else; if it fails, the built-in model or the original text is used. The key stays in the settings file and is left out of exports.") {
        Toggle("Use the local server", isOn: Binding(get: { endpoint.enabled }, set: { endpoint.enabled = $0; onChange() }))
          .toggleStyle(.switch).labelsHidden()
          .flowRow("Active", caption: "Adds “Local server” to the model choices for automatic and the box.")
        FlowPicker(selection: Binding(get: { endpoint.preset }, set: choosePreset), options: LocalEndpointPreset.allCases.map {
          FlowOption($0, $0.displayName)
        })
        .flowRow("Server")
        FlowRow("Address", caption: addressCaption) {
          TextField("http://127.0.0.1:8072", text: $address)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 160, idealWidth: 240, maxWidth: 260)
            .onSubmit(saveAddress)
        }
        FlowRow("Model", caption: "From the server's model list.") {
          HStack(spacing: 8) {
            FlowPicker(selection: Binding(get: { endpoint.model }, set: { endpoint.model = $0; onChange() }), options: modelOptions, fallbackTitle: "Choose a model")
            Button { Task { await check() } } label: { Image(systemName: "arrow.clockwise") }
              .buttonStyle(.flowCompact)
              .help("Load the model list")
              .accessibilityLabel("Load the model list")
          }
        }
        FlowRow("Key", caption: "Optional; only if the server asks for one.") {
          SecureField("None", text: $key)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 120, idealWidth: 200, maxWidth: 220)
            .onSubmit { endpoint.apiKey = key }
        }
        FlowPicker(selection: Binding(get: { endpoint.timeoutSeconds }, set: { endpoint.timeoutSeconds = $0 }),
                   options: [10, 20, 30, 60, 120].map { FlowOption($0, "\($0) s") })
          .flowRow("Time limit")
        FlowRow("Connection", caption: statusText) {
          Button("Test connection") { Task { await check() } }
            .buttonStyle(.flowCompact)
            .disabled(status == .checking)
        }
      }
    }
    .onAppear {
      address = endpoint.address
      key = endpoint.apiKey
    }
    .onDisappear {
      saveAddress()
      if key != endpoint.apiKey { endpoint.apiKey = key }
    }
  }

  private var addressCaption: String {
    LoopbackAddress.url(from: address) == nil ? "Not allowed: use localhost, 127.0.0.1 or ::1." : "Address of the server on this Mac."
  }

  private var modelOptions: [FlowOption<String>] {
    var names = serverModels
    if !endpoint.model.isEmpty, !names.contains(endpoint.model) { names.insert(endpoint.model, at: 0) }
    return (endpoint.model.isEmpty ? [FlowOption("", "Choose a model")] : []) + names.map { FlowOption($0, $0) }
  }

  private var statusText: String {
    switch status {
    case .idle: "Checks the address and loads the model list."
    case .checking: "Checking…"
    case let .connected(count): "Connected · \(count) model\(count == 1 ? "" : "s")"
    case let .failed(message): message
    }
  }

  private func choosePreset(_ preset: LocalEndpointPreset) {
    let usedDefault = LocalEndpointPreset.allCases.contains { $0.defaultAddress == endpoint.address }
    endpoint.preset = preset
    // Only replace an address the user did not type themselves.
    if usedDefault || endpoint.address.isEmpty {
      endpoint.address = preset.defaultAddress
      address = preset.defaultAddress
    }
    serverModels = []
    status = .idle
    onChange()
  }

  private func saveAddress() {
    // Saved only when it points at this Mac; otherwise the field keeps the typed text and the caption explains.
    guard LoopbackAddress.url(from: address) != nil, address != endpoint.address else { return }
    endpoint.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    onChange()
  }

  private func check() async {
    saveAddress()
    if key != endpoint.apiKey { endpoint.apiKey = key }
    status = .checking
    do {
      serverModels = try await LocalEndpointClient.models(endpoint)
      status = .connected(serverModels.count)
    } catch {
      status = .failed(error.localizedDescription)
    }
  }
}
