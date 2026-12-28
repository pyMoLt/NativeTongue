import ComposableArchitecture
import HexCore
import SwiftUI
import UniformTypeIdentifiers

struct LexiconView: View {
  @Bindable var store: StoreOf<LexiconFeature>

  var body: some View {
    FlowPage("Vocabulary", subtitle: "Your terms and word packs correct spelling and misrecognitions", symbol: "character.book.closed") {
      userLexiconSection
      packsSection
      snippetsSection
      FlowAdvancedSection("Advanced", subtitle: "Learned corrections and automatic domain replacement") {
        learnedSection
        behaviourSection
      }
    }
    .task { store.send(.task) }
    .fileImporter(
      isPresented: $store.isImporterPresented,
      allowedContentTypes: [.json],
      allowsMultipleSelection: true
    ) { result in
      if case let .success(urls) = result { store.send(.importPacks(urls)) }
    }
    .alert("Vocabulary", isPresented: Binding(
      get: { store.errorMessage != nil },
      set: { if !$0 { store.send(.binding(.set(\.errorMessage, nil))) } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.errorMessage ?? "")
    }
  }

  // MARK: User lexicon

  private var userLexiconSection: some View {
    FlowGroup(String(localized: "Your terms · \(store.userEntries.count)"), footer: "Variants are always replaced; similar-sounding words only when “Auto” is on. Select a row and press ⌫ to remove it.", grouped: false) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search your terms", text: $store.searchText)
          .textFieldStyle(.plain)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .flowCard()

      Table(store.filteredEntries, selection: $store.selection) {
        TableColumn("Spelling") { entry in
          Text(entry.term).fontWeight(.medium)
        }
        TableColumn("Variants (replaced)") { entry in
          Text(entry.aliases.joined(separator: ", "))
            .foregroundStyle(.secondary)
        }
        TableColumn("Profile") { entry in
          Text((entry.profile.map(Self.profileName) ?? "All").uiLocalized)
            .foregroundStyle(.secondary)
        }
        .width(90)
        TableColumn("Auto") { entry in
          Toggle("", isOn: Binding(
            get: { entry.autoReplace },
            set: { value in
              var updated = entry
              updated.autoReplace = value
              store.send(.updateEntry(entry.id, updated))
            }
          ))
          .labelsHidden()
          .toggleStyle(.checkbox)
          .help("Automatically replace similar-sounding misrecognitions")
        }
        .width(44)
      }
      .tableStyle(.inset(alternatesRowBackgrounds: false))
      .scrollContentBackground(.hidden)
      .frame(minHeight: 180, maxHeight: 320)
      .padding(8)
      .flowPanel()
      .onDeleteCommand { store.send(.deleteSelected) }

      HStack(spacing: 8) {
        TextField("Term (e.g. SwiftUI)", text: $store.draftTerm)
          .flowField()
          .onSubmit { store.send(.addDraft) }
        TextField("Variants (comma-sep.)", text: $store.draftAliases)
          .flowField()
          .onSubmit { store.send(.addDraft) }
        FlowPicker(
          selection: $store.draftProfile,
          options: [FlowOption(ASRProfile?.none, "All profiles")] + ASRProfile.allCases.map { FlowOption(Optional($0), Self.profileName($0)) },
          width: 118
        )
        Button {
          store.send(.addDraft)
        } label: {
          Label("Add", systemImage: "plus")
        }
        .buttonStyle(.flowPrimary)
        .disabled(store.draftTerm.trimmingCharacters(in: .whitespaces).isEmpty)
        Button(role: .destructive) {
          store.send(.deleteSelected)
        } label: {
          Image(systemName: "trash")
            .frame(width: 16, height: 14)
        }
        .buttonStyle(.flow)
        .disabled(store.selection.isEmpty)
        .help("Remove selected term")
        .accessibilityLabel("Remove selected term")
      }
    }
  }

  // MARK: Snippets

  private var snippetsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Snippets", footer: "Say the trigger with a brief pause before and after. {date} and {time} expand automatically.", grouped: store.snippets.isEmpty) {
        if store.snippets.isEmpty {
          FlowEmptyState(symbol: "text.badge.plus", title: "No snippets yet", message: "Expand short spoken triggers into reusable text.")
        } else {
          ForEach(store.snippets) { snippet in
            SnippetEditor(snippet: snippet) { store.send(.updateSnippet($0)) } onDelete: { store.send(.deleteSnippet(snippet.id)) }
          }
        }
      }
      HStack {
        Spacer()
        Button {
          store.send(.addSnippet)
        } label: {
          Label("Add snippet", systemImage: "plus")
        }
        .buttonStyle(.flow)
      }
    }
  }

  // MARK: Learned corrections

  @ViewBuilder
  private var learnedSection: some View {
    FlowGroup("Learned from your corrections", footer: "Corrections made by hand in the dictation box are counted; once the threshold is reached, NativeTongue offers to always replace them.") {
      ForEach(store.learnedCorrections) { item in
        FlowRow("\(item.original) → \(item.replacement)",
                caption: item.declined ? String(localized: "\(item.count)× · not offered again") : "\(item.count)×") {
          Button(role: .destructive) {
            store.send(.deleteLearnedCorrection(item.id))
          } label: {
            Image(systemName: "trash")
          }
          .buttonStyle(.flowQuiet)
          .help("Forget this correction")
          .accessibilityLabel("Forget \(item.original) → \(item.replacement)")
        }
      }
      FlowStepperRow(
        title: "Ask after",
        caption: "How many identical corrections before offering “Always replace?”",
        valueText: "\(store.hexSettings.textProcessing.learnCorrectionThreshold)×",
        value: Binding(
          get: { store.hexSettings.textProcessing.learnCorrectionThreshold },
          set: { value in store.$hexSettings.withLock { $0.textProcessing.learnCorrectionThreshold = min(max(value, 1), 5) } }
        ),
        range: 1 ... 5
      )
    }
  }

  // MARK: Packs

  private var packsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Word packs", footer: "Domain word lists for suggestions and automatic correction. They stay on this Mac and are never sent to the speech model.") {
        if store.packs.isEmpty {
          FlowEmptyState(symbol: "books.vertical", title: "No word packs yet", message: "Import word pack JSON files to add domain terms.")
        } else {
          ForEach(store.packs) { pack in
            FlowRow(Self.packName(pack.id),
                    caption: String(localized: "\(pack.entryCount.formatted()) terms") + " · \(ByteCountFormatter.string(fromByteCount: Int64(pack.fileBytes), countStyle: .file))\(pack.license.map { " · \($0)" } ?? "")") {
              HStack(spacing: 10) {
                Button(role: .destructive) {
                  store.send(.removePack(pack.id))
                } label: {
                  Image(systemName: "trash")
                }
                .buttonStyle(.flowQuiet)
                .help("Remove word pack")
                .accessibilityLabel("Remove word pack \(Self.packName(pack.id))")
                Toggle("", isOn: Binding(
                  get: { store.hexSettings.activeLexiconPacks.contains(pack.id) },
                  set: { store.send(.setPackActive(pack.id, $0)) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel("Use \(Self.packName(pack.id))")
              }
            }
          }
        }
      }
      HStack {
        // Opens the release page in the browser; the app itself downloads nothing.
        Link(destination: URL(string: "https://github.com/pyMoLt/NativeTongue/releases/latest")!) {
          Label("Get word packs", systemImage: "arrow.up.right.square")
        }
        .flowFont(.callout)
        .help("Opens the NativeTongue release page with the word packs in your browser.")
        Spacer()
        if store.isImporting { ProgressView().controlSize(.small) }
        Button {
          store.send(.binding(.set(\.isImporterPresented, true)))
        } label: {
          Label("Add word pack…", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.flow)
      }
    }
  }

  private var behaviourSection: some View {
    FlowGroup("Correction") {
      Toggle(isOn: Binding(
        get: { store.hexSettings.autoReplaceTermsLiteral },
        set: { value in store.$hexSettings.withLock { $0.autoReplaceTermsLiteral = value } }
      )) {
        FlowLabel("Automatically correct domain terms in Literal mode",
                  caption: "Replaces clearly misheard domain terms; every change is underlined in the dictation box.")
      }
    }
  }

  static func profileName(_ profile: ASRProfile) -> String {
    switch profile {
    case .general: "General"
    case .medical: "Medical"
    case .technical: "Technical"
    }
  }

  static func packName(_ id: String) -> String {
    switch id {
    case "medical-de": "Medical (German)"
    case "medical-en": "Medical (English)"
    case "anatomy-la": "Anatomy (Latin)"
    case "technical": "Technology & software"
    default: id
    }
  }
}

/// One snippet: trigger phrase and (multi-line) text, edited in place.
private struct SnippetEditor: View {
  let snippet: TextSnippet
  let onChange: (TextSnippet) -> Void
  let onDelete: () -> Void
  @State private var trigger = ""
  @State private var text = ""

  var body: some View {
    FlowBlock {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: "text.badge.plus")
            .foregroundStyle(.tint)
          TextField("Trigger, e.g. my address", text: $trigger)
            .textFieldStyle(.plain)
            .flowFont(.body, weight: .medium)
          if !snippet.isActive {
            Text(trigger.isEmpty ? "No trigger" : "No text yet")
              .flowFont(.caption)
              .foregroundStyle(.secondary)
          }
          Button(role: .destructive, action: onDelete) {
            Image(systemName: "trash")
          }
          .buttonStyle(.flowQuiet)
          .help("Delete snippet")
          .accessibilityLabel("Delete snippet \(snippet.trigger)")
        }
        TextEditor(text: $text)
          .flowFont(.body)
          .scrollContentBackground(.hidden)
          .frame(minHeight: 54, maxHeight: 120)
          .accessibilityLabel("Text for \(snippet.trigger)")
      }
    }
    .onAppear {
      trigger = snippet.trigger
      text = snippet.text
    }
    .onChange(of: trigger) { _, value in
      guard value != snippet.trigger else { return }
      var updated = snippet
      updated.trigger = value
      onChange(updated)
    }
    .onChange(of: text) { _, value in
      guard value != snippet.text else { return }
      var updated = snippet
      updated.text = value
      onChange(updated)
    }
  }
}
