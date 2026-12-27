import HexCore

/// Segmented options for the performance modes: full title, short form and symbol, so narrow
/// windows or large text show "Low" or symbols instead of cut-off words.
extension PerformanceMode {
  static var flowOptions: [FlowOption<PerformanceMode>] {
    allCases.map { FlowOption($0, $0.displayName, short: $0 == .lowEnergy ? "Low" : nil, compactSymbol: $0.symbolName) }
  }

  var symbolName: String {
    switch self {
    case .lowEnergy: "leaf"
    case .balanced: "gauge.with.dots.needle.50percent"
    case .maxSpeed: "hare"
    case .autoPower: "bolt.badge.automatic"
    }
  }
}

extension EffectivePerformance {
  static var flowOptions: [FlowOption<EffectivePerformance>] {
    allCases.map { FlowOption($0, $0.displayName, short: $0 == .lowEnergy ? "Low" : nil, compactSymbol: $0.symbolName) }
  }

  var symbolName: String {
    switch self {
    case .lowEnergy: "leaf"
    case .balanced: "gauge.with.dots.needle.50percent"
    case .maxSpeed: "hare"
    }
  }
}
