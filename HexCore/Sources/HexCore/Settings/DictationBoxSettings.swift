import Foundation

/// How action buttons in the dictation box are labeled.
public enum DictationBoxButtonLabels: String, Codable, CaseIterable, Equatable, Sendable {
	case iconsOnly
	case iconsAndLabels

	public var displayName: String {
		switch self {
		case .iconsOnly: "Icons"
		case .iconsAndLabels: "Icons & labels"
		}
	}
}

/// Default window layering for the dictation box (live-pinnable per session via the pin button).
public enum DictationBoxWindowBehavior: String, Codable, CaseIterable, Equatable, Sendable {
	case alwaysOnTop
	case normalWindow

	public var displayName: String {
		switch self {
		case .alwaysOnTop: "Always on top"
		case .normalWindow: "Normal window"
		}
	}
}

/// Which keyboard shortcut confirms and inserts the dictation box text.
public enum DictationBoxConfirmKey: String, Codable, CaseIterable, Equatable, Sendable {
	/// Command + Return confirms; plain Return inserts a newline.
	case commandReturn
	/// Plain Return confirms; Shift + Return inserts a newline.
	case returnKey
	/// Only clicking the Insert button confirms.
	case buttonOnly

	public var displayName: String {
		switch self {
		case .commandReturn: "⌘↩"
		case .returnKey: "↩ Enter"
		case .buttonOnly: "Off"
		}
	}
}

/// What pressing Escape does inside the dictation box when no popover is open.
public enum DictationBoxEscapeBehavior: String, Codable, CaseIterable, Equatable, Sendable {
	/// Closes an empty box immediately; asks before discarding when text is present.
	case closeEmptyOrPrompt
	/// Closes suggestion popovers only; never closes the box.
	case popoversOnly

	public var displayName: String {
		switch self {
		case .closeEmptyOrPrompt: "Close / prompt"
		case .popoversOnly: "Popovers only"
		}
	}
}

/// Which optional sections are shown directly in the Standard dictation box toolbar/footer.
/// Hidden controls remain accessible via the "…" menu.
public struct DictationBoxToolbarOptions: Codable, Equatable, Sendable {
	public var showFormattingBar = true
	public var showFontControls = true
	public var showSpellingButton = true
	public var showSnippetsButton = true
	public var showWordCount = true

	public init(
		showFormattingBar: Bool = true,
		showFontControls: Bool = true,
		showSpellingButton: Bool = true,
		showSnippetsButton: Bool = true,
		showWordCount: Bool = true
	) {
		self.showFormattingBar = showFormattingBar
		self.showFontControls = showFontControls
		self.showSpellingButton = showSpellingButton
		self.showSnippetsButton = showSnippetsButton
		self.showWordCount = showWordCount
	}

	private enum CodingKeys: String, CodingKey {
		case showFormattingBar, showFontControls, showSpellingButton, showSnippetsButton, showWordCount
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = DictationBoxToolbarOptions()
		showFormattingBar = (try? c.decodeIfPresent(Bool.self, forKey: .showFormattingBar)) ?? d.showFormattingBar
		showFontControls = (try? c.decodeIfPresent(Bool.self, forKey: .showFontControls)) ?? d.showFontControls
		showSpellingButton = (try? c.decodeIfPresent(Bool.self, forKey: .showSpellingButton)) ?? d.showSpellingButton
		showSnippetsButton = (try? c.decodeIfPresent(Bool.self, forKey: .showSnippetsButton)) ?? d.showSnippetsButton
		showWordCount = (try? c.decodeIfPresent(Bool.self, forKey: .showWordCount)) ?? d.showWordCount
	}
}

/// Extended behaviour, layout customization and keyboard shortcuts for the dictation box (3.5 R2).
public struct DictationBoxConfig: Codable, Equatable, Sendable {
	public var buttonLabels: DictationBoxButtonLabels = .iconsOnly
	public var windowBehavior: DictationBoxWindowBehavior = .alwaysOnTop
	public var confirmKey: DictationBoxConfirmKey = .commandReturn
	public var escapeBehavior: DictationBoxEscapeBehavior = .closeEmptyOrPrompt
	/// When true, clicking Copy / ⌘⇧C copies to clipboard and closes the box; when false, keeps the box open.
	public var copyClosesBox = false
	public var toolbar = DictationBoxToolbarOptions()

	public init() {}

	private enum CodingKeys: String, CodingKey {
		case buttonLabels, windowBehavior, confirmKey, escapeBehavior, copyClosesBox, toolbar
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let d = DictationBoxConfig()
		buttonLabels = (try? c.decodeIfPresent(DictationBoxButtonLabels.self, forKey: .buttonLabels)) ?? d.buttonLabels
		windowBehavior = (try? c.decodeIfPresent(DictationBoxWindowBehavior.self, forKey: .windowBehavior)) ?? d.windowBehavior
		confirmKey = (try? c.decodeIfPresent(DictationBoxConfirmKey.self, forKey: .confirmKey)) ?? d.confirmKey
		escapeBehavior = (try? c.decodeIfPresent(DictationBoxEscapeBehavior.self, forKey: .escapeBehavior)) ?? d.escapeBehavior
		copyClosesBox = (try? c.decodeIfPresent(Bool.self, forKey: .copyClosesBox)) ?? d.copyClosesBox
		toolbar = (try? c.decodeIfPresent(DictationBoxToolbarOptions.self, forKey: .toolbar)) ?? d.toolbar
	}
}
