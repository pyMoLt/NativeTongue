import HexCore
import SwiftUI

/// Compact popover for teaching a misrecognized word to the personal vocabulary
/// directly from History or the Menu Bar panel.
struct QuickLearnPopover: View {
  let transcriptText: String
  let defaultLanguage: String
  let onSave: (LexiconEntry) -> Void
  let onDismiss: () -> Void

  @State private var misheard = ""
  @State private var correct = ""
  @State private var selectedProfile: ASRProfile? = nil
  @FocusState private var correctFocused: Bool

  private var candidates: [String] {
    QuickLearnEntryBuilder.candidateWords(in: transcriptText, limit: 12)
  }

  private var canSave: Bool {
    !correct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 7) {
        Image(systemName: "character.book.closed")
          .foregroundStyle(.tint)
        Text("Add to Vocabulary")
          .flowFont(.headline)
      }

      if !candidates.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text("Tap a misheard word from this transcript")
            .flowFont(.caption)
            .foregroundStyle(.secondary)
          FlowLayout(spacing: 5) {
            ForEach(candidates, id: \.self) { word in
              let isPicked = misheard.caseInsensitiveCompare(word) == .orderedSame
              Button {
                misheard = word
                if correct.isEmpty { correct = word }
                correctFocused = true
              } label: {
                Text(word)
                  .flowFont(.caption, weight: isPicked ? .semibold : .regular)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3)
                  .background(isPicked ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06), in: Capsule())
                  .foregroundStyle(isPicked ? Color.accentColor : .primary)
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

      VStack(alignment: .leading, spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Misheard as (optional)")
            .flowFont(.caption)
            .foregroundStyle(.secondary)
          TextField("e.g. Gwen", text: $misheard)
            .textFieldStyle(.roundedBorder)
        }

        VStack(alignment: .leading, spacing: 3) {
          Text("Correct spelling")
            .flowFont(.caption)
            .foregroundStyle(.secondary)
          TextField("e.g. Qwen", text: $correct)
            .textFieldStyle(.roundedBorder)
            .focused($correctFocused)
            .onSubmit { saveAndClose() }
        }

        HStack {
          Text("Profile")
            .flowFont(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          FlowPicker(
            selection: $selectedProfile,
            options: [FlowOption<ASRProfile?>(nil, "All profiles")] + ASRProfile.allCases.map { FlowOption(Optional($0), $0.displayName) },
            width: 150
          )
        }
      }

      HStack {
        Spacer()
        Button("Cancel", action: onDismiss)
          .buttonStyle(.flowQuiet)
        Button("Save") { saveAndClose() }
          .buttonStyle(.flowPrimary)
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
      }
    }
    .padding(14)
    .frame(width: 296)
    .onAppear { correctFocused = true }
  }

  private func saveAndClose() {
    guard let entry = QuickLearnEntryBuilder.makeEntry(
      misheard: misheard,
      correct: correct,
      language: defaultLanguage,
      profile: selectedProfile
    ) else { return }
    onSave(entry)
    onDismiss()
  }
}
