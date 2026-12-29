import AppKit
import ComposableArchitecture
import HexCore
import SwiftUI
import UniformTypeIdentifiers

/// Profiles: settings bundles for kinds of work, chosen by the app
/// you dictate into.
struct ProfilesPageView: View {
  @Bindable var store: StoreOf<AppFeature>
  @State private var editing: DictationProfile?

  private var profiles: ProfileSettings { store.hexSettings.profiles }

  var body: some View {
    FlowPage("Profiles", subtitle: "Mode, vocabulary and style per app", symbol: "person.2.crop.square.stack") {
      FlowGroup("Choosing a profile", footer: profiles.switchByApp
        ? "Apps listed in a profile use it; all others use the profile above."
        : "Every dictation uses the profile chosen above.") {
        Toggle(isOn: Binding(
          get: { profiles.switchByApp },
          set: { value in store.$hexSettings.withLock { $0.profiles.switchByApp = value } }
        )) {
          FlowLabel("Switch profile by app")
        }
        FlowPicker(
          selection: Binding(
            get: { profiles.manualProfileID },
            set: { value in store.$hexSettings.withLock { $0.profiles.manualProfileID = value } }
          ),
          options: profiles.profiles.map { FlowOption($0.id, $0.name, systemImage: $0.symbol) }
        )
        .flowRow(profiles.switchByApp ? "Profile for all other apps" : "Profile")
      }

      VStack(alignment: .leading, spacing: 8) {
        FlowGroup("Profiles") {
          ForEach(profiles.profiles) { profile in
            FlowRow(profile.name, caption: summary(profile), systemImage: profile.symbol) {
              HStack(spacing: 8) {
                if profile.id == profiles.manualProfileID { Badge(text: "Default", style: .accent) }
                Button("Edit") { editing = profile }
                  .buttonStyle(.flowCompact)
              }
            }
          }
        }
        HStack {
          Spacer()
          Button {
            editing = DictationProfile(id: "custom-\(UUID().uuidString.prefix(8).lowercased())", name: "New profile", symbol: "star")
          } label: {
            Label("New profile", systemImage: "plus")
          }
          .buttonStyle(.flow)
        }
      }
    }
    .sheet(item: $editing) { profile in
      ProfileEditor(
        profile: profile,
        isNew: !profiles.profiles.contains { $0.id == profile.id },
        styles: store.hexSettings.postProcessing.allStyles,
        packs: store.lexicon.packs.map { ($0.id, LexiconView.packName($0.id)) },
        onSave: { saved in store.$hexSettings.withLock { $0.profiles.save(saved) } },
        onRestore: { store.$hexSettings.withLock { $0.profiles.restore(profile.id) } },
        onDelete: { store.$hexSettings.withLock { $0.profiles.delete(profile.id) } }
      )
      .flowThemed(store.hexSettings.appearance)
    }
  }

  private func summary(_ profile: DictationProfile) -> String {
    var parts: [String] = [profile.domain.displayName.uiLocalized]
    if let mode = profile.mode { parts.append(mode.title) }
    if let style = profile.aiStyleID { parts.append("Style: ".uiLocalized + store.hexSettings.postProcessing.style(id: style).name.uiLocalized) }
    if profile.aiAutomatic == false { parts.append("Post-processing off".uiLocalized) }
    let apps = profile.apps.map(\.name)
    parts.append(apps.isEmpty ? "no apps".uiLocalized : apps.prefix(3).joined(separator: ", ") + (apps.count > 3 ? " +\(apps.count - 3)" : ""))
    return parts.joined(separator: " · ")
  }
}

extension DictationMode {
  var title: String {
    switch self {
    case .normal: "Normal"
    case .literal: "Literal"
    case .streaming: "Streaming"
    }
  }
}

/// Edits a profile. Every setting can keep the global value ("Global").
private struct ProfileEditor: View {
  @State var profile: DictationProfile
  let isNew: Bool
  let styles: [AIStyle]
  let packs: [(id: String, name: String)]
  let onSave: (DictationProfile) -> Void
  let onRestore: () -> Void
  let onDelete: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var confirmDelete = false

  private static let symbols = [
    "person.crop.circle", "envelope", "chevron.left.forwardslash.chevron.right", "cross.case", "doc.text",
    "graduationcap", "briefcase", "bubble.left.and.bubble.right", "book", "star",
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      PageHeader(title: isNew ? "New profile" : profile.name, subtitle: "“Global” keeps the setting from the other pages", symbol: profile.symbol)
      ScrollView {
        VStack(alignment: .leading, spacing: FlowMetrics.groupSpacing) {
          FlowGroup("Profile") {
            FlowRow("Name") {
              TextField("Name", text: $profile.name)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .frame(width: 220)
            }
            FlowRow("Symbol") {
              HStack(spacing: 4) {
                ForEach(Self.symbols, id: \.self) { symbol in
                  Button { profile.symbol = symbol } label: {
                    Image(systemName: symbol)
                      .frame(width: 24, height: 24)
                      .foregroundStyle(profile.symbol == symbol ? Color.white : Color.primary)
                      .background(profile.symbol == symbol ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear), in: Circle())
                  }
                  .buttonStyle(.plain)
                  .accessibilityLabel(symbol)
                }
              }
            }
          }

          FlowGroup("Dictation") {
            FlowSegmented(selection: $profile.domain, options: ASRProfile.allCases.map { FlowOption($0, $0.displayName) }, width: 220)
              .flowRow("Vocabulary domain", caption: "Your terms for this domain and its model.")
            FlowPicker(
              selection: $profile.mode,
              options: [FlowOption(DictationMode?.none, "Global")] + DictationMode.allCases.map { FlowOption(Optional($0), $0.title) },
              width: 220
            )
            .flowRow("Mode")
            FlowPicker(
              selection: packSelection,
              options: [FlowOption("global", "Global"), FlowOption("none", "None")]
                + packs.map { FlowOption($0.id, $0.name) }
                + (packs.count > 1 ? [FlowOption("all", "All installed")] : []),
              width: 220
            )
            .flowRow("Word packs")
          }

          FlowGroup("Formatting", footer: "“Global” uses Commands and Formatting.") {
            triState("Spoken punctuation in Normal", $profile.spokenPunctuationInNormal)
            triState("Code formatting", $profile.codeFormatting)
          }

          FlowGroup("Post-processing") {
            triState("Automatic post-processing", $profile.aiAutomatic)
            FlowPicker(
              selection: $profile.aiStyleID,
              options: [FlowOption(String?.none, "Global")] + styles.map { FlowOption(Optional($0.id), $0.name, systemImage: $0.symbol) },
              width: 220
            )
            .flowRow("Style", caption: "Used for automatic post-processing and the Dictation Box.")
            FlowPicker(
              selection: $profile.contextUse,
              options: [FlowOption(ContextUse?.none, "Global")] + ContextUse.allCases.map { FlowOption(Optional($0), $0.displayName) },
              width: 220
            )
            .flowRow("Context from the text field", caption: "What is used is set on the Post-Processing page.")
          }

          VStack(alignment: .leading, spacing: 8) {
            if !profile.apps.isEmpty {
              FlowGroup("Apps", footer: "An app belongs to one profile only.") {
                ForEach(profile.apps) { app in
                  FlowRow(app.name, caption: app.bundleID) {
                    Button {
                      profile.apps.removeAll { $0.bundleID == app.bundleID }
                    } label: {
                      Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.flowQuiet)
                    .accessibilityLabel("Remove \(app.name)")
                  }
                }
              }
            }
            HStack(spacing: 8) {
              if profile.apps.isEmpty {
                Text("No apps assigned yet.").flowFont(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Menu {
                ForEach(runningApps, id: \.bundleID) { app in
                  Button(app.name) { add(app) }
                }
              } label: {
                Label("Running app", systemImage: "plus")
              }
              .menuStyle(.button)
              .buttonStyle(.flowCompact)
              .fixedSize()
              Button("Choose app…") { chooseApp() }
                .buttonStyle(.flowCompact)
            }
          }
        }
      }
      HStack {
        if profile.isBuiltIn, !isNew {
          Button("Restore default") { onRestore(); dismiss() }
            .buttonStyle(.flow)
        }
        if !profile.isBuiltIn, !isNew {
          Button("Delete", role: .destructive) { confirmDelete = true }
            .buttonStyle(.flowDestructive)
        }
        Spacer()
        Button("Cancel") { dismiss() }
          .buttonStyle(.flowQuiet)
        Button("Save") { onSave(profile); dismiss() }
          .buttonStyle(.flowPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(profile.name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .padding(24)
    .frame(width: 640, height: FlowSheet.height(720))
    .background(FlowBackdrop())
    .confirmationDialog("Delete \(profile.name)?", isPresented: $confirmDelete) {
      Button("Delete", role: .destructive) { onDelete(); dismiss() }
    } message: {
      Text("Its apps use the default profile again.")
    }
  }

  private var packSelection: Binding<String> {
    Binding(
      get: {
        guard let selected = profile.lexiconPacks else { return "global" }
        if selected.isEmpty { return "none" }
        if selected.count == 1 { return selected[0] }
        return "all"
      },
      set: { value in
        switch value {
        case "global": profile.lexiconPacks = nil
        case "none": profile.lexiconPacks = []
        case "all": profile.lexiconPacks = packs.map(\.id)
        default: profile.lexiconPacks = [value]
        }
      }
    )
  }

  private func triState(_ title: String, _ value: Binding<Bool?>) -> some View {
    FlowSegmented(selection: value, options: [FlowOption(Bool?.none, "Global"), FlowOption(Optional(true), "On"), FlowOption(Optional(false), "Off")], width: 220)
      .flowRow(title)
  }

  private var runningApps: [ProfileApp] {
    NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
      .compactMap { app in app.bundleIdentifier.map { ProfileApp(bundleID: $0, name: app.localizedName ?? $0) } }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private func add(_ app: ProfileApp) {
    guard !profile.apps.contains(app) else { return }
    profile.apps.append(app)
  }

  private func chooseApp() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    for url in panel.urls {
      guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
      let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? url.deletingPathExtension().lastPathComponent
      add(ProfileApp(bundleID: id, name: name))
    }
  }
}
