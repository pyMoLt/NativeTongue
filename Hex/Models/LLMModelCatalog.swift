import Foundation
import HexCore

/// A small drafter model that proposes several tokens which the model then checks in one step
/// (model card → Acceleration). Greedy outputs stay the model's own.
struct LLMAccelerator: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable { case mtp, assistant, dspark }

  let kind: Kind
  let repository: String
  let revision: String
  let downloadSize: String
  /// Extra memory while the model is loaded, in GB.
  let ramGB: Double
  /// Tokens per verification step.
  let blockSize: Int
  /// Expected speed-up as 1–3 steps.
  let gain: Int
  let license: String
}

/// A language model for AI post-processing (bundled `llm-models.json` or a
/// Hugging Face link the user added).
struct LLMModelDescriptor: Codable, Equatable, Identifiable, Sendable {
  enum SizeClass: String, Codable, Sendable { case tiny, small, medium, large, custom }
  enum Speed: String, Codable, Sendable { case fastest, fast, medium, slow, unknown }
  enum UseCase: String, Codable, Sendable { case auto, box }
  /// Browse categories (Language models → Browse all models).
  enum Category: String, Codable, CaseIterable, Sendable {
    case compact, balanced, large, specialized

    var title: String {
      switch self {
      case .compact: "Compact (< 2B)"
      case .balanced: "Balanced (2B–4B)"
      case .large: "Large (> 4B)"
      case .specialized: "Specialized"
      }
    }
  }

  let id: String
  let displayName: String
  let family: String
  let repository: String
  let revision: String
  let variant: String
  let downloadSize: String
  let license: String
  let sizeClass: SizeClass
  let speed: Speed
  let recommendedFor: [UseCase]
  let experimental: Bool
  let languages: [String]
  let blurb: String
  /// Parameters in billions (effective for MoE/per-layer-embedding models); feeds the size filter.
  var parameterBillions: Double?
  /// Approximate memory while loaded, in GB; feeds the memory filter.
  var ramEstimateGB: Double?
  /// Explicit category; otherwise derived from the parameter count.
  var categoryOverride: Category?
  /// One of the curated start recommendations ("compact", "allround", "specialized").
  var featuredSlot: String?
  /// Optional drafter for faster generation.
  var accelerator: LLMAccelerator?
  /// Replaced by a newer variant: still usable and listed while installed, no longer offered.
  var legacy: Bool?

  var isLegacy: Bool { legacy == true }
  /// The external endpoint (server on this Mac) as a model choice.
  var isEndpoint: Bool { id == LLMModelCatalog.endpointModelID }

  var isCustom: Bool { sizeClass == .custom }

  var category: Category {
    if let categoryOverride { return categoryOverride }
    guard let params = parameterBillions else { return .balanced }
    if params < 2 { return .compact }
    if params <= 4 { return .balanced }
    return .large
  }

  private enum CodingKeys: String, CodingKey {
    case id, displayName, family, repository, revision, variant, downloadSize, license, sizeClass, speed
    case recommendedFor, experimental, languages, blurb, parameterBillions, ramEstimateGB, featuredSlot, accelerator, legacy
    case categoryOverride = "category"
  }

  init(custom model: CustomLLMModel) {
    id = model.id
    displayName = model.repository.split(separator: "/").last.map(String.init) ?? model.repository
    family = "Hugging Face"
    repository = model.repository
    revision = model.revision
    variant = model.modelType ?? "unknown"
    downloadSize = ByteCountFormatter.string(fromByteCount: model.downloadBytes, countStyle: .file)
    license = model.license ?? "see model page"
    sizeClass = .custom
    speed = .unknown
    recommendedFor = []
    experimental = true
    languages = []
    blurb = "Added from a Hugging Face link. Not tested by NativeTongue — check the result before relying on it."
    parameterBillions = nil
    ramEstimateGB = model.downloadBytes > 0 ? Double(model.downloadBytes) / 1e9 * 1.1 : nil
    categoryOverride = nil
    featuredSlot = nil
    accelerator = nil
    legacy = nil
  }

  init(endpoint: LocalEndpointSettings) {
    id = LLMModelCatalog.endpointModelID
    displayName = "Local server · \(endpoint.model)"
    family = endpoint.preset.displayName
    repository = ""
    revision = ""
    variant = endpoint.preset.displayName
    downloadSize = "–"
    license = "see server"
    sizeClass = .custom
    speed = .unknown
    recommendedFor = []
    experimental = true
    languages = []
    blurb = "Runs on a local server on this Mac."
    parameterBillions = nil
    ramEstimateGB = nil
    categoryOverride = nil
    featuredSlot = nil
    accelerator = nil
    legacy = nil
  }

  /// Apple's on-device model (source Apple Intelligence).
  init(appleIntelligence: Void) {
    id = AppleIntelligenceModel.id
    displayName = "Apple Intelligence"
    family = "Apple"
    repository = ""
    revision = ""
    variant = "On-device"
    downloadSize = "–"
    license = "Apple"
    sizeClass = .custom
    speed = .unknown
    recommendedFor = []
    experimental = true
    languages = []
    blurb = "Apple's on-device model from Apple Intelligence."
    parameterBillions = nil
    ramEstimateGB = nil
    categoryOverride = nil
    featuredSlot = nil
    accelerator = nil
    legacy = nil
  }

  var isAppleIntelligence: Bool { id == AppleIntelligenceModel.id }
}

enum LLMModelCatalog {
  /// Parsed once; the curated list is a bundled, immutable resource.
  static let bundled: [LLMModelDescriptor] = {
    guard let url = Bundle.main.url(forResource: "llm-models", withExtension: "json")
      ?? Bundle.main.url(forResource: "llm-models", withExtension: "json", subdirectory: "Data"),
      let data = try? Data(contentsOf: url)
    else { return [] }
    return (try? JSONDecoder().decode([LLMModelDescriptor].self, from: data)) ?? []
  }()

  /// Model choice for the external endpoint (only while it is usable).
  static let endpointModelID = LLMEndpointModel.id

  static func all(settings: PostProcessingSettings) -> [LLMModelDescriptor] {
    bundled + settings.customModels.map(LLMModelDescriptor.init(custom:))
      + (settings.source == .server && settings.endpoint.isUsable ? [LLMModelDescriptor(endpoint: settings.endpoint)] : [])
      + (settings.source == .appleIntelligence ? [LLMModelDescriptor(appleIntelligence: ())] : [])
  }

  /// An installed built-in model to fall back on when the external endpoint fails.
  static func endpointFallback(settings: PostProcessingSettings, isInstalled: (LLMModelDescriptor) -> Bool) -> LLMModelDescriptor? {
    let installed = (bundled + settings.customModels.map(LLMModelDescriptor.init(custom:))).filter(isInstalled)
    return installed.first { $0.recommendedFor.contains(.auto) } ?? installed.first
  }

  static func descriptor(id: String, settings: PostProcessingSettings) -> LLMModelDescriptor? {
    all(settings: settings).first { $0.id == id }
  }

  /// True when the drafter of `model` is switched on in the settings.
  static func isAccelerated(_ model: LLMModelDescriptor, settings: PostProcessingSettings) -> Bool {
    model.accelerator != nil && settings.acceleratedModels.contains(model.id)
  }

  /// The curated start recommendations, in slot order.
  static let featuredSlots = ["compact", "allround", "specialized"]

  static func featured(_ models: [LLMModelDescriptor]) -> [LLMModelDescriptor] {
    featuredSlots.compactMap { slot in models.first { $0.featuredSlot == slot } }
  }

  /// Suggested default for a use case (first catalog entry recommended for it).
  static func recommended(for useCase: LLMModelDescriptor.UseCase) -> LLMModelDescriptor? {
    bundled.first { $0.recommendedFor.contains(useCase) }
  }
}

/// Filters of "Browse all models" (AI Post-Processing). Pure logic, tested in LLMModelCatalogTests.
struct LLMModelFilter: Equatable {
  enum Scope: String, CaseIterable { case all, installed, compact, balanced, large, specialized }
  enum Params: String, CaseIterable { case any, under4, atLeast4 }
  enum Memory: String, CaseIterable { case any, under2, from2to4, over4 }
  enum SpeedFilter: String, CaseIterable { case any, fastest, fast, balanced }

  var category: Scope = .all
  var params: Params = .any
  var memory: Memory = .any
  var speed: SpeedFilter = .any
  var search = ""

  var isDefault: Bool { self == LLMModelFilter() }

  func matches(_ model: LLMModelDescriptor, installed: Bool) -> Bool {
    switch category {
    case .all: break
    case .installed: if !installed { return false }
    case .compact: if model.category != .compact { return false }
    case .balanced: if model.category != .balanced { return false }
    case .large: if model.category != .large { return false }
    case .specialized: if model.category != .specialized { return false }
    }
    if params != .any {
      guard let value = model.parameterBillions else { return false }
      if params == .under4, value >= 4 { return false }
      if params == .atLeast4, value < 4 { return false }
    }
    if memory != .any {
      guard let ram = model.ramEstimateGB else { return false }
      switch memory {
      case .any: break
      case .under2: if ram >= 2 { return false }
      case .from2to4: if ram < 2 || ram > 4 { return false }
      case .over4: if ram <= 4 { return false }
      }
    }
    switch speed {
    case .any: break
    case .fastest: if model.speed != .fastest { return false }
    case .fast: if model.speed != .fast { return false }
    case .balanced: if model.speed != .medium { return false }
    }
    let query = search.trimmingCharacters(in: .whitespaces)
    if !query.isEmpty {
      let haystack = "\(model.displayName) \(model.family) \(model.variant) \(model.repository)"
      if !haystack.localizedCaseInsensitiveContains(query) { return false }
    }
    return true
  }
}
