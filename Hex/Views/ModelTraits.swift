import SwiftUI

/// Key facts of a model as small symbols instead of text: levels (one to three filled segments
/// next to a symbol) and single marks. Every item carries a help text and an accessibility label.
struct ModelTraits: View {
  struct Item: Identifiable {
    let id: String
    let symbol: String
    /// 1…3 filled segments; nil for a single mark.
    let level: Int?
    let help: String
  }

  let items: [Item]
  @Environment(\.flowTheme) private var theme

  var body: some View {
    HStack(spacing: 10 * theme.textScale) {
      ForEach(items) { item in
        HStack(spacing: 3 * theme.textScale) {
          Image(systemName: item.symbol)
            .font(.system(size: 11 * theme.textScale, weight: .semibold))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
          if let level = item.level {
            LevelSegments(level: level)
          }
        }
        .help(item.help.uiLocalized)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.help.uiLocalized)
      }
    }
    .fixedSize()
  }
}

/// Three upright segments, `level` of them in the accent colour.
struct LevelSegments: View {
  let level: Int
  @Environment(\.flowTheme) private var theme

  var body: some View {
    HStack(spacing: 2 * theme.textScale) {
      ForEach(0 ..< 3, id: \.self) { index in
        Capsule()
          .fill(index < level ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.secondary.opacity(0.25)))
          .frame(width: 4 * theme.textScale, height: 10 * theme.textScale)
      }
    }
  }
}

extension ModelTraits.Item {
  static func speed(_ level: Int) -> Self {
    Self(id: "speed", symbol: "hare", level: level, help: "Speed: \(Self.word(level)) of 3")
  }

  static func accuracy(_ level: Int, basis: String) -> Self {
    Self(id: "accuracy", symbol: "scope", level: level, help: "Accuracy: \(Self.word(level)) of 3 (\(basis))")
  }

  static func quality(_ level: Int) -> Self {
    Self(id: "quality", symbol: "text.quote", level: level, help: "Wording quality: \(Self.word(level)) of 3 (follows the model size)")
  }

  static let medical = Self(id: "medical", symbol: "cross.case", level: nil, help: "Specialised for medical terms")
  static let live = Self(id: "live", symbol: "dot.radiowaves.left.and.right", level: nil, help: "Live streaming while you speak")

  static func acceleration(_ level: Int) -> Self {
    Self(id: "gain", symbol: "bolt.fill", level: level,
         help: "Estimated speed-up: \(Self.word(level)) of 3. It differs by Mac and style; try it on yours.")
  }

  static func extraMemory(_ gigabytes: Double) -> Self {
    Self(id: "memory", symbol: "memorychip", level: nil,
         help: String(format: "Uses about %.1f GB more memory while the model is loaded", gigabytes))
  }

  private static func word(_ level: Int) -> String {
    switch level {
    case ...1: "1"
    case 2: "2"
    default: "3"
    }
  }
}
