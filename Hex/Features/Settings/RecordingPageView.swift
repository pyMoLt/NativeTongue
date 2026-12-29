import ComposableArchitecture
import HexCore
import SwiftUI

/// Recording: everyday shortcut, microphone and chimes up front;
/// key timing, instant start, audio behaviour and extra shortcuts under Advanced.
struct RecordingPageView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  let microphonePermission: PermissionStatus
  @State private var showsDirectModeShortcuts = false

  private static let systemDefaultTag = "__system_default__"
  private var settings: HexSettings { store.hexSettings }

  var body: some View {
    FlowPage("Recording", subtitle: "Dictation shortcut, microphone and chimes", symbol: "keyboard") {
      dictationKeyGroup
      microphoneGroup
      soundGroup

      FlowAdvancedSection("Advanced", subtitle: "Key timing, instant start, audio, global shortcuts") {
        keyAdvancedGroup
        recordingAdvancedGroup
        shortcutsGroup
      }
    }
    .task { await store.send(.task).finish() }
  }

  // MARK: Core groups

  private var dictationKeyGroup: some View {
    let hotKey = settings.hotkey
    let key = store.isSettingHotKey ? nil : hotKey.key
    let modifiers = store.isSettingHotKey ? store.currentModifiers : hotKey.modifiers
    return FlowGroup("Dictation key", footer: String(localized: "\(settings.stopKey.symbol) stops a running dictation.")) {
      FlowRow("Shortcut", caption: store.isSettingHotKey ? "Press the new key combination." : "Click to change.") {
        HotKeyView(modifiers: modifiers, key: key, isActive: store.isSettingHotKey)
          .contentShape(Capsule())
          .onTapGesture { store.send(.startSettingHotKey) }
          .accessibilityAddTraits(.isButton)
          .accessibilityLabel("Change dictation shortcut")
      }
      FlowPicker(
        selection: Binding(
          get: { settings.handsFreeMode },
          set: { mode in store.$hexSettings.withLock { $0.handsFreeMode = mode } }
        ),
        options: [
          FlowOption(HandsFreeMode.off, "Off"),
          FlowOption(.doubleTapToLock, "Double-tap to lock"),
        ] + (hotKey.key != nil ? [FlowOption(.doubleTapOnly, "Double-tap only")] : [])
          + [FlowOption(.tapToToggle, "Tap to toggle")]
      )
      .flowRow("Hands-free", caption: handsFreeCaption)
      FlowSegmented(
        selection: Binding(get: { settings.stopKey }, set: { key in store.$hexSettings.withLock { $0.stopKey = key } }),
        options: StopKey.allCases.map { FlowOption($0, $0.symbol) }
      )
      .flowRow("Stop key")
      FlowSegmented(
        selection: Binding(get: { settings.stopAIFirst }, set: { value in store.$hexSettings.withLock { $0.stopAIFirst = value } }),
        options: [FlowOption(true, "Post-processing"), FlowOption(false, "Everything")]
      )
      .flowRow("Stops", caption: settings.stopAIFirst ? "A press stops post-processing; a second one right after stops the dictation." : nil)
    }
  }

  private var handsFreeCaption: String {
    switch settings.handsFreeMode {
    case .off: "Hold to speak; release to stop."
    case .doubleTapToLock: "Hold to speak, or double-tap to record hands-free."
    case .doubleTapOnly: "Double-tap starts and stops recording."
    case .tapToToggle: "Hold to speak, or tap once to start and again to stop."
    }
  }

  private var inputDeviceOptions: [FlowOption<String>] {
    var options = [FlowOption(Self.systemDefaultTag, store.defaultInputDeviceName.map { String(localized: "Default (\($0))") } ?? "System default")]
    options += store.availableInputDevices.map { FlowOption($0.id, $0.name) }
    if let missingSelectedDeviceID {
      options.append(FlowOption(missingSelectedDeviceID, "Unavailable device"))
    }
    return options
  }

  private var microphoneGroup: some View {
    FlowGroup("Microphone", footer: microphonePermission == .granted ? nil : "Allow microphone access under General to pick a device.") {
      if microphonePermission == .granted {
        FlowRow("Input device", caption: missingSelectedDeviceID != nil ? "Disconnected — using system default." : nil) {
          HStack(spacing: 6) {
            FlowPicker(
              selection: selectedDeviceTag,
              options: inputDeviceOptions,
              fallbackTitle: "System default",
              width: FlowMetrics.controlWidth - FlowAccessory.slot
            )
            Button {
              store.send(.loadAvailableInputDevices)
            } label: {
              FlowAccessory.icon("arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh input devices")
            .accessibilityLabel("Refresh input devices")
          }
        }
      } else {
        FlowRow("Input device", caption: "Using system default microphone.") {
          Text("System default").flowFont(.callout).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var soundGroup: some View {
    FlowGroup("Sounds") {
      Toggle(isOn: Binding(
        get: { settings.soundEffectsEnabled },
        set: { store.send(.setSoundEffectsEnabled($0)) }
      )) {
        FlowLabel("Soft chimes", caption: "A subtle sound at the start and end.")
      }
      FlowSliderRow(
        title: "Chime volume",
        valueText: "\(Int((volumePercentage * 100).rounded())) %",
        value: Binding(
          get: { volumePercentage },
          set: { store.send(.setSoundEffectsVolume(max(0, min(1, $0)) * HexSettings.baseSoundEffectsVolume)) }
        ),
        range: 0 ... 1
      )
      .disabled(!settings.soundEffectsEnabled)
    }
  }

  // MARK: Advanced groups

  private var keyAdvancedGroup: some View {
    let hotKey = settings.hotkey
    return FlowGroup("Key & timing") {
      if !store.isSettingHotKey, hotKey.key == nil, !hotKey.modifiers.isEmpty {
        ForEach(hotKey.modifiers.kinds.filter(\.supportsSideSelection), id: \.self) { kind in
          FlowSegmented(
            selection: Binding(
              get: { hotKey.modifiers.side(for: kind) ?? .either },
              set: { store.send(.setModifierSide(kind, $0)) }
            ),
            options: Modifier.Side.allCases.map { FlowOption($0, $0.displayName) }
          )
          .flowRow(String(localized: "\(kind.symbol) \(kind.displayName.uiLocalized) side"), caption: "Which side of the keyboard triggers dictation.")
        }
      }
      if settings.handsFreeMode != .off {
        FlowSegmented(
          selection: Binding(
            get: { settings.doubleTapSpeed },
            set: { speed in store.$hexSettings.withLock { $0.doubleTapSpeed = speed } }
          ),
          options: [FlowOption(DoubleTapSpeed.fast, "Fast"), FlowOption(.normal, "Normal"), FlowOption(.slow, "Slow")]
        )
        .flowRow(settings.handsFreeMode == .tapToToggle ? "Tap speed" : "Double-tap speed",
                 caption: settings.handsFreeMode == .tapToToggle ? "How short a press counts as a tap." : "Time between the two taps.")
      }
      if hotKey.key == nil {
        FlowSliderRow(
          title: "Minimum press duration",
          caption: "Ignores brief modifier taps.",
          valueText: "\(settings.minimumKeyTime.formatted(.number.precision(.fractionLength(1)))) s",
          value: Binding(get: { settings.minimumKeyTime }, set: { store.send(.setMinimumKeyTime($0)) }),
          range: 0.0 ... 2.0,
          step: 0.1
        )
      }
      Toggle(isOn: Binding(
        get: { settings.superFastModeEnabled },
        set: { store.send(.toggleSuperFastMode($0)) }
      )) {
        FlowLabel("Instant start", caption: "Keeps a short audio buffer so the first syllable is never cut.")
      }
    }
  }

  private var recordingAdvancedGroup: some View {
    FlowGroup("Audio & power") {
      FlowPicker(
        selection: Binding(
          get: { settings.recordingAudioBehavior },
          set: { store.send(.setRecordingAudioBehavior($0)) }
        ),
        options: [
          FlowOption(RecordingAudioBehavior.pauseMedia, "Pause media", systemImage: "pause"),
          FlowOption(.mute, "Mute volume", systemImage: "speaker.slash"),
          FlowOption(.doNothing, "Do nothing", systemImage: "hand.raised.slash"),
        ]
      )
      .flowRow("Other audio", caption: "Behaviour for music and videos while dictating.")

      Toggle(isOn: Binding(
        get: { settings.preventSystemSleep },
        set: { store.send(.togglePreventSystemSleep($0)) }
      )) {
        FlowLabel("Keep Mac awake while recording")
      }

    }
  }

  private var shortcutsGroup: some View {
    let conflicts = settings.shortcutConflicts()
    return VStack(alignment: .leading, spacing: 8) {
      FlowGroup("Global shortcuts", footer: "System-wide shortcuts; each needs a modifier key.") {
        shortcutRow(
          slot: .pasteLastTranscript,
          title: "Paste last transcript",
          caption: "Inserts your last dictation into the active app."
        )
        shortcutRow(
          slot: .copyLastTranscript,
          title: "Copy last transcript",
          caption: "Copies your last dictation without pasting."
        )
        shortcutRow(
          slot: .cycleMode,
          title: "Cycle dictation mode",
          caption: "Switches between Normal, Literal and Streaming."
        )
        shortcutRow(
          slot: .dictationBox,
          title: "Dictation Box",
          caption: "Opens or closes the floating Dictation Box."
        )
        shortcutRow(
          slot: .menuPanel,
          title: "Menu bar panel",
          caption: "Opens or closes the menu bar panel for quick switching."
        )
        shortcutRow(
          slot: .commandMode,
          title: "Command Mode",
          caption: settings.postProcessing.isAIAvailable && settings.postProcessing.commandModeEnabled
            ? "Select text in any app and speak what to do with it."
            : "Switch it on under Post-Processing → Command Mode."
        )

        Button {
          withAnimation(.smooth(duration: 0.2)) { showsDirectModeShortcuts.toggle() }
        } label: {
          HStack {
            FlowLabel("Direct mode shortcuts", caption: "Optional keys for Normal, Literal or Streaming.")
            Spacer()
            Image(systemName: "chevron.right")
              .flowFont(.caption, weight: .semibold)
              .rotationEffect(.degrees(showsDirectModeShortcuts ? 90 : 0))
              .foregroundStyle(.secondary)
          }
          .padding(FlowMetrics.rowInsets)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if showsDirectModeShortcuts {
          shortcutRow(slot: .normalMode, title: "Normal mode", caption: nil)
          shortcutRow(slot: .literalMode, title: "Literal mode", caption: nil)
          shortcutRow(slot: .streamingMode, title: "Streaming mode", caption: nil)
        }
      }

      if !conflicts.isEmpty {
        let summary = conflicts
          .sorted { $0.key.rawValue < $1.key.rawValue }
          .map { "\($0.key.shortLabel) conflicts with \($0.value.joined(separator: ", "))" }
          .joined(separator: " · ")
        FlowNote(String(localized: "Duplicate shortcut: \(summary)."), systemImage: "exclamationmark.triangle.fill", tone: .warning)
      }
    }
  }

  private func shortcutRow(slot: GlobalShortcutSlot, title: String, caption: String?) -> some View {
    let hotKey = settings.shortcut(for: slot)
    let capturing = store.capturingShortcutSlot == slot
    let key = capturing ? nil : hotKey?.key
    let modifiers = capturing ? store.currentShortcutModifiers : (hotKey?.modifiers ?? .init(modifiers: []))
    return FlowRow(
      title,
      caption: capturing ? "Press a modifier plus a key (Esc to cancel)." : caption
    ) {
      HStack(spacing: 8) {
        HotKeyView(modifiers: modifiers, key: key, isActive: capturing)
          .contentShape(Capsule())
          .onTapGesture { store.send(.startSettingGlobalShortcut(slot)) }
          .accessibilityAddTraits(.isButton)
          .accessibilityLabel("Change \(title) shortcut")
        if hotKey != nil, !capturing {
          Button {
            store.send(.clearGlobalShortcut(slot))
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.flowQuiet)
          .help("Clear shortcut")
          .accessibilityLabel("Clear \(title) shortcut")
        }
      }
    }
  }

  // MARK: Helpers

  private var selectedDeviceTag: Binding<String> {
    Binding(
      get: { settings.selectedMicrophoneID ?? Self.systemDefaultTag },
      set: { store.send(.setSelectedMicrophoneID($0 == Self.systemDefaultTag ? nil : $0)) }
    )
  }

  private var missingSelectedDeviceID: String? {
    guard let selectedID = settings.selectedMicrophoneID,
          !store.availableInputDevices.contains(where: { $0.id == selectedID })
    else { return nil }
    return selectedID
  }

  private var volumePercentage: Double {
    guard HexSettings.baseSoundEffectsVolume > 0 else { return 0 }
    return max(0, min(1, settings.soundEffectsVolume / HexSettings.baseSoundEffectsVolume))
  }
}
