import HexCore

/// Where each stored setting lives in the interface: one home page, and the places that
/// show the same setting again as a mirror (same stored value, same name). Internal values
/// have no control. A test checks that every stored `HexSettings` field is listed here, so a
/// new setting cannot ship without a place in the interface.
enum SettingsHome {
  enum Place: Hashable {
    case page(AppFeature.ActiveTab)
    case menuBarPanel
    /// Stored for the app's own use (migrations, onboarding, derived values); no control.
    case `internal`
  }

  struct Entry {
    let home: Place
    var mirrors: [Place] = []
  }

  static let entries: [String: Entry] = [
    // Recording
    "hotkey": Entry(home: .page(.recording)),
    "soundEffectsEnabled": Entry(home: .page(.recording)),
    "soundEffectsVolume": Entry(home: .page(.recording)),
    "selectedMicrophoneID": Entry(home: .page(.recording)),
    "hotkeyTapToggle": Entry(home: .page(.recording)),
    "doubleTapLockEnabled": Entry(home: .page(.recording)),
    "useDoubleTapOnly": Entry(home: .page(.recording)),
    "doubleTapSpeed": Entry(home: .page(.recording)),
    "minimumKeyTime": Entry(home: .page(.recording)),
    "superFastModeEnabled": Entry(home: .page(.recording)),
    "stopKey": Entry(home: .page(.recording)),
    "stopAIFirst": Entry(home: .page(.recording)),
    "recordingAudioBehavior": Entry(home: .page(.recording)),
    "preventSystemSleep": Entry(home: .page(.recording)),
    "globalShortcuts": Entry(home: .page(.recording)),
    "pasteLastTranscriptHotkey": Entry(home: .page(.recording)),
    "commandModeHotkey": Entry(home: .page(.recording)),
    // Overview (quick access whose home is the Overview itself)
    "dictationMode": Entry(home: .page(.dictation), mirrors: [.menuBarPanel]),
    "outputLanguage": Entry(home: .page(.dictation), mirrors: [.menuBarPanel]),
    // Dictation Box
    "dictationBoxEnabledNormal": Entry(home: .page(.dictationBox), mirrors: [.page(.dictation)]),
    "dictationBoxEnabledLiteral": Entry(home: .page(.dictationBox), mirrors: [.page(.dictation)]),
    "dictationBoxEnabledStreaming": Entry(home: .page(.dictationBox)),
    "boxOpenTiming": Entry(home: .page(.dictationBox)),
    "boxOutputFormat": Entry(home: .page(.dictationBox)),
    "boxAutoCloseSeconds": Entry(home: .page(.dictationBox)),
    "boxVoiceActionsEnabled": Entry(home: .page(.dictationBox)),
    "dictationBoxConfig": Entry(home: .page(.dictationBox)),
    // Streaming (sub-values also on Dictation Box, Vocabulary, Formatting, Models)
    "streaming": Entry(home: .page(.streaming), mirrors: [.page(.dictationBox), .page(.vocabulary), .page(.remappings), .page(.models)]),
    // Profiles
    "profiles": Entry(home: .page(.profiles), mirrors: [.page(.dictation), .menuBarPanel]),
    // Models
    "selectedModel": Entry(home: .page(.models)),
    "literalModel": Entry(home: .page(.models)),
    "modelBiasing": Entry(home: .page(.models)),
    "whisperGapFill": Entry(home: .page(.models)),
    // Post-Processing (memory rows also on Performance)
    "postProcessing": Entry(home: .page(.postProcessing), mirrors: [.page(.performance), .page(.remappings)]),
    // Commands
    "spokenCommandPauseSeconds": Entry(home: .page(.commands)),
    "englishCommandsEnabled": Entry(home: .page(.commands)),
    "textProcessing": Entry(home: .page(.commands), mirrors: [.page(.remappings), .page(.vocabulary)]),
    // Vocabulary
    "autoReplaceTermsLiteral": Entry(home: .page(.vocabulary)),
    "activeLexiconPacks": Entry(home: .page(.vocabulary)),
    // Formatting
    "numberFormattingEnabled": Entry(home: .page(.remappings)),
    "agentFormattingEnabled": Entry(home: .page(.remappings)),
    "wordRemovalsEnabled": Entry(home: .page(.remappings)),
    "wordRemovals": Entry(home: .page(.remappings)),
    "wordRemappings": Entry(home: .page(.remappings)),
    "lowercaseTranscripts": Entry(home: .page(.remappings)),
    "removePunctuation": Entry(home: .page(.remappings)),
    // Files
    "subtitleLayout": Entry(home: .page(.files)),
    // History
    "saveTranscriptionHistory": Entry(home: .page(.history)),
    "maxHistoryEntries": Entry(home: .page(.history)),
    "historyText": Entry(home: .page(.history)),
    "historyKeepsRecordings": Entry(home: .page(.history)),
    // General
    "openOnLogin": Entry(home: .page(.settings)),
    "showDockIcon": Entry(home: .page(.settings)),
    "useClipboardPaste": Entry(home: .page(.settings)),
    "copyToClipboard": Entry(home: .page(.settings)),
    "diagnosticsEnabled": Entry(home: .page(.settings)),
    // Performance (memory rows also on Models)
    "performance": Entry(home: .page(.performance), mirrors: [.page(.dictation), .page(.models)]),
    "idleUnloadMinutes": Entry(home: .page(.performance), mirrors: [.page(.models)]),
    "prewarmOnModeSwitch": Entry(home: .page(.performance), mirrors: [.page(.models)]),
    // Appearance
    "appearance": Entry(home: .page(.appearance)),
    "boxFontName": Entry(home: .page(.appearance)),
    "boxFontSize": Entry(home: .page(.appearance)),
    // No control
    "asrProfile": Entry(home: .internal),
    "profileModelSelections": Entry(home: .internal),
    "generalVocabulary": Entry(home: .internal),
    "medicalVocabulary": Entry(home: .internal),
    "technicalVocabulary": Entry(home: .internal),
    "hasCompletedModelBootstrap": Entry(home: .internal),
    "hasCompletedStorageMigration": Entry(home: .internal),
    "hasMigratedLexicon": Entry(home: .internal),
    "hasCompletedV2Onboarding": Entry(home: .internal),
  ]
}
