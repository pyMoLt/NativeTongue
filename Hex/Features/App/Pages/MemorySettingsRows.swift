import HexCore
import SwiftUI

/// The memory rows that Performance → Memory, Models → Advanced and Post-Processing →
/// Advanced share: one stored value each, the same name in every place.
enum MemorySettingsRows {
  /// Minutes after which an idle speech model is unloaded (0 = keep loaded).
  static let speechOptions: [FlowOption<Int>] = [
    FlowOption(0, "Keep loaded"),
    FlowOption(2, "After 2 minutes"),
    FlowOption(5, "After 5 minutes"),
    FlowOption(10, "After 10 minutes"),
    FlowOption(30, "After 30 minutes"),
  ]

  /// One choice over the text model's unload policy and idle time: 0 = keep loaded,
  /// -1 = after each task, otherwise minutes of idle time.
  static let textOptions: [FlowOption<Int>] = [
    FlowOption(0, "Keep loaded"),
    FlowOption(-1, "After each task"),
  ] + [1, 2, 5, 10, 30].map { FlowOption($0, String(localized: "After \($0) min")) }

  static func textChoice(_ post: PostProcessingSettings) -> Int {
    switch post.unloadPolicy {
    case .never: 0
    case .afterEachTask: -1
    case .afterIdle: post.idleUnloadMinutes
    }
  }

  static func apply(textChoice: Int, to post: inout PostProcessingSettings) {
    switch textChoice {
    case 0: post.unloadPolicy = .never
    case -1: post.unloadPolicy = .afterEachTask
    default:
      post.unloadPolicy = .afterIdle
      post.idleUnloadMinutes = textChoice
    }
  }
}

struct SpeechUnloadRow: View {
  @Binding var minutes: Int

  var body: some View {
    FlowPicker(selection: $minutes, options: MemorySettingsRows.speechOptions)
      .flowRow("Unload the speech model")
  }
}

struct PrepareSpeechRow: View {
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) {
      FlowLabel("Prepare speech model on mode switch", caption: "Loads the Normal or Literal model when you switch modes.")
    }
  }
}

struct TextUnloadRow: View {
  @Binding var post: PostProcessingSettings

  var body: some View {
    FlowPicker(
      selection: Binding(
        get: { MemorySettingsRows.textChoice(post) },
        set: { MemorySettingsRows.apply(textChoice: $0, to: &post) }
      ),
      options: MemorySettingsRows.textOptions
    )
    .flowRow("Unload the text model")
  }
}

struct PrepareTextRow: View {
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) {
      FlowLabel("Prepare text model when dictation starts", caption: "Loads it while you speak, so post-processing starts at once.")
    }
  }
}
