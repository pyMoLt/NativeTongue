import Foundation

extension String {
  /// The text in the user's language from `Localizable.xcstrings`, keyed by the English text;
  /// unchanged when there is no translation. Used by components that take plain strings, without
  /// the markdown and format handling of `LocalizedStringKey`.
  var uiLocalized: String {
    Bundle.main.localizedString(forKey: self, value: self, table: nil)
  }
}
