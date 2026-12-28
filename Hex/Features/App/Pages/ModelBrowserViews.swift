import HexCore
import SwiftUI

// MARK: - Shared pieces

/// One-line row of selectable pills (categories).
struct FlowPillBar<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [FlowOption<Value>]
  @Environment(\.flowTheme) private var theme

  var body: some View {
    FlowLayout(spacing: 6) {
      ForEach(options) { option in
        let selected = option.value == selection
        Button {
          withAnimation(theme.animation(.smooth(duration: 0.2))) { selection = option.value }
        } label: {
          Text(option.title.uiLocalized)
            .flowFont(.caption, weight: selected ? .semibold : .regular)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(Color.primary.opacity(0.06)), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(selected ? 0 : 0.08), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
}

/// Compact menu chip: "Memory: Any ▾".
struct FlowFilterChip<Value: Hashable>: View {
  let title: String
  @Binding var selection: Value
  let options: [FlowOption<Value>]
  let defaultValue: Value
  @Environment(\.flowTheme) private var theme

  var body: some View {
    let active = selection != defaultValue
    Menu {
      Picker(title.uiLocalized, selection: $selection) {
        ForEach(options) { Text($0.title.uiLocalized).tag($0.value) }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    } label: {
      HStack(spacing: 4) {
        Text("\(title): \(options.first { $0.value == selection }?.title ?? "")")
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
      }
      .flowFont(.caption, weight: active ? .semibold : .regular)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .foregroundStyle(active ? theme.accent : Color.primary)
      .background((active ? theme.accent.opacity(0.12) : Color.primary.opacity(0.06)), in: Capsule())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
  }
}

/// Collapsible "Browse all … (N)" header used by both model pages.
struct FlowBrowseSection<Filters: View, Results: View>: View {
  let title: String
  let count: Int
  /// Snapshot tests only; the section starts collapsed in the app.
  var initiallyExpanded = false
  @ViewBuilder var filters: Filters
  @ViewBuilder var results: Results
  @State private var expandedState: Bool?
  @Environment(\.flowTheme) private var theme

  private var isExpanded: Bool { expandedState ?? initiallyExpanded }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        withAnimation(theme.animation(.smooth(duration: 0.24))) { expandedState = !isExpanded }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "square.grid.2x2")
            .flowFont(size: 13, weight: .semibold)
            .foregroundStyle(isExpanded ? theme.accent : .secondary)
            .frame(width: 20)
          Text(verbatim: "\(title.uiLocalized) (\(count))").flowFont(.body, weight: .medium).foregroundStyle(.primary)
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .flowFont(.caption, weight: .semibold)
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(FlowMetrics.rowInsets)
        .frame(minHeight: FlowMetrics.rowMinHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .flowCard()
      if isExpanded {
        VStack(alignment: .leading, spacing: 10) {
          filters
          results
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
  }
}

struct FlowSearchField: View {
  @Binding var text: String
  var prompt = "Search"

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(prompt, text: $text).textFieldStyle(.plain)
      if !text.isEmpty {
        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear search")
      }
    }
    .flowFont(.callout)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Color.primary.opacity(0.05), in: Capsule())
    .frame(maxWidth: 220)
  }
}

// MARK: - Language models

struct LLMModelBrowser: View {
  let models: [LLMModelDescriptor]
  let installed: Set<String>
  let row: (LLMModelDescriptor) -> AnyView
  var initiallyExpanded = false
  @State private var filter = LLMModelFilter()

  var body: some View {
    let visible = models.filter { filter.matches($0, installed: installed.contains($0.id)) }
    FlowBrowseSection(title: "Browse all models", count: models.count, initiallyExpanded: initiallyExpanded) {
      FlowPillBar(selection: $filter.category, options: [
        FlowOption(.all, "All"),
        FlowOption(.installed, "Installed"),
        FlowOption(.compact, "Compact (< 2B)"),
        FlowOption(.balanced, "Balanced (2B–4B)"),
        FlowOption(.large, "Large (> 4B)"),
        FlowOption(.specialized, "Specialized"),
      ])
      HStack(spacing: 6) {
        FlowFilterChip(title: "Parameters", selection: $filter.params, options: [
          FlowOption(.any, "Any"), FlowOption(.under4, "< 4B"), FlowOption(.atLeast4, "≥ 4B"),
        ], defaultValue: .any)
        FlowFilterChip(title: "Memory", selection: $filter.memory, options: [
          FlowOption(.any, "Any"), FlowOption(.under2, "< 2 GB"), FlowOption(.from2to4, "2–4 GB"), FlowOption(.over4, "> 4 GB"),
        ], defaultValue: .any)
        FlowFilterChip(title: "Speed", selection: $filter.speed, options: [
          FlowOption(.any, "Any"), FlowOption(.fastest, "Fastest"), FlowOption(.fast, "Fast"), FlowOption(.balanced, "Balanced"),
        ], defaultValue: .any)
        Spacer(minLength: 8)
        FlowSearchField(text: $filter.search, prompt: "Name or family")
      }
    } results: {
      if visible.isEmpty {
        FlowBrowseEmptyState { filter = LLMModelFilter() }
      } else {
        ForEach(visible) { model in row(model) }
      }
    }
  }
}

// MARK: - Speech models

struct SpeechModelBrowser: View {
  let models: [LocalASRModelDescriptor]
  let installed: Set<String>
  let row: (LocalASRModelDescriptor) -> AnyView
  var initiallyExpanded = false
  @State private var filter = LocalASRModelFilter()

  var body: some View {
    let visible = models.filter { filter.matches($0, installed: installed.contains($0.internalName)) }
    FlowBrowseSection(title: "Browse all speech models", count: models.count, initiallyExpanded: initiallyExpanded) {
      FlowPillBar(selection: $filter.category, options: [
        FlowOption(.all, "All"),
        FlowOption(.installed, "Installed"),
        FlowOption(.highAccuracy, "High Accuracy"),
        FlowOption(.fastLight, "Fast & Light"),
        FlowOption(.streaming, "Streaming"),
        FlowOption(.experimental, "Experimental / Core AI"),
      ])
      HStack(spacing: 6) {
        FlowFilterChip(title: "Memory", selection: $filter.memory, options: [
          FlowOption(.any, "Any"), FlowOption(.under1, "< 1 GB"), FlowOption(.from1to2, "1–2 GB"), FlowOption(.over2, "> 2 GB"),
        ], defaultValue: .any)
        FlowFilterChip(title: "Runtime", selection: $filter.runtime, options: [
          FlowOption(.any, "Any"), FlowOption(.coreML, "Core ML"), FlowOption(.mlx, "MLX"), FlowOption(.apple, "Apple"),
        ], defaultValue: .any)
        FlowFilterChip(title: "Speed", selection: $filter.speed, options: [
          FlowOption(.any, "Any"), FlowOption(.fastest, "Fastest"), FlowOption(.fast, "Fast"), FlowOption(.balanced, "Balanced"),
        ], defaultValue: .any)
        Spacer(minLength: 8)
        FlowSearchField(text: $filter.search, prompt: "Name or runtime")
      }
    } results: {
      if visible.isEmpty {
        FlowBrowseEmptyState { filter = LocalASRModelFilter() }
      } else {
        ForEach(visible) { model in row(model) }
      }
    }
  }
}

struct FlowBrowseEmptyState: View {
  let reset: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      Text("No model matches these filters.").flowFont(.callout).foregroundStyle(.secondary)
      Button("Reset filters", action: reset).buttonStyle(.flowCompact)
    }
    .frame(maxWidth: .infinity)
    .padding(20)
    .flowCard()
  }
}
