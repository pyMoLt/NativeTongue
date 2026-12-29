import SwiftUI

/// One model in a `FlowModelMenu`.
struct FlowModelMenuItem: Identifiable, Equatable {
  let id: String
  let title: String
  /// Size, memory or runtime, shown under the title.
  var detail: String?
  /// SF Symbols for speed-ups or traits, shown at the end of the row.
  var symbols: [String] = []
  /// Heading the item is listed under; items keep their order within a section.
  var section: String
}

/// Model chooser with the same pill as `FlowPicker`, opening its own list: models grouped
/// under headings, with size and speed-up symbols, keyboard and VoiceOver friendly.
struct FlowModelMenu: View {
  @Binding var selection: String
  let items: [FlowModelMenuItem]
  var placeholder = "Choose a model"
  var width: CGFloat = FlowMetrics.controlWidth
  /// Optional last row, e.g. "Manage models…".
  var footerTitle: String?
  var onFooter: (() -> Void)?

  @State private var isOpen = false
  @Environment(\.flowTheme) private var theme
  @Environment(\.isEnabled) private var isEnabled

  private var selected: FlowModelMenuItem? { items.first { $0.id == selection } }

  var body: some View {
    let scale = max(1, theme.textScale)
    FlowWidthSteps(width: width * scale) { stepWidth in
      Button { isOpen.toggle() } label: {
        HStack(spacing: 6) {
          Text((selected?.title ?? placeholder).uiLocalized)
            .flowFont(.callout, weight: .medium)
            .foregroundStyle(selected == nil ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 4)
          Image(systemName: "chevron.up.chevron.down")
            .flowFont(.caption2, weight: .semibold)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(width: stepWidth, height: FlowMetrics.controlHeight * scale)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .help(selected?.title.uiLocalized ?? placeholder.uiLocalized)
      .accessibilityLabel(selected?.title.uiLocalized ?? placeholder.uiLocalized)
      .accessibilityHint("Opens the list of models")
    }
    .opacity(isEnabled ? 1 : 0.5)
    .popover(isPresented: $isOpen, arrowEdge: .bottom) {
      FlowModelMenuList(
        selection: $selection,
        items: items,
        footerTitle: footerTitle,
        onFooter: onFooter,
        close: { isOpen = false }
      )
      .environment(\.flowTheme, theme)
    }
  }
}

struct FlowModelMenuList: View {
  @Binding var selection: String
  let items: [FlowModelMenuItem]
  let footerTitle: String?
  let onFooter: (() -> Void)?
  let close: () -> Void

  @State private var highlighted: String?
  @FocusState private var focused: Bool
  @Environment(\.flowTheme) private var theme

  private var sections: [(title: String, items: [FlowModelMenuItem])] {
    var order: [String] = []
    var grouped: [String: [FlowModelMenuItem]] = [:]
    for item in items {
      if grouped[item.section] == nil { order.append(item.section) }
      grouped[item.section, default: []].append(item)
    }
    return order.map { ($0, grouped[$0] ?? []) }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(sections, id: \.title) { section in
          Text(section.title.uiLocalized)
            .flowFont(size: 11, weight: .semibold)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
          ForEach(section.items) { item in row(item) }
        }
        if let footerTitle, let onFooter {
          Divider().padding(.vertical, 4)
          Button {
            close()
            onFooter()
          } label: {
            Text(footerTitle.uiLocalized)
              .flowFont(.callout)
              .foregroundStyle(theme.accent)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(6)
    }
    .frame(width: 320 * max(1, theme.textScale))
    .frame(maxHeight: 380 * max(1, theme.textScale))
    .fixedSize(horizontal: false, vertical: true)
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onAppear {
      highlighted = selection.isEmpty ? items.first?.id : selection
      focused = true
    }
    .onKeyPress(.downArrow) { move(1) }
    .onKeyPress(.upArrow) { move(-1) }
    .onKeyPress(.return) {
      if let highlighted { choose(highlighted) }
      return .handled
    }
  }

  private func move(_ step: Int) -> KeyPress.Result {
    let ids = sections.flatMap { $0.items.map(\.id) }
    guard !ids.isEmpty else { return .ignored }
    let index = highlighted.flatMap { ids.firstIndex(of: $0) } ?? (step > 0 ? -1 : ids.count)
    highlighted = ids[min(max(index + step, 0), ids.count - 1)]
    return .handled
  }

  private func choose(_ id: String) {
    selection = id
    close()
  }

  private func row(_ item: FlowModelMenuItem) -> some View {
    let isSelected = item.id == selection
    let isHighlighted = item.id == highlighted
    return Button { choose(item.id) } label: {
      HStack(alignment: .center, spacing: 8) {
        Image(systemName: "checkmark")
          .flowFont(.caption, weight: .semibold)
          .foregroundStyle(theme.accent)
          .opacity(isSelected ? 1 : 0)
          .frame(width: 14)
        VStack(alignment: .leading, spacing: 1) {
          Text(item.title.uiLocalized)
            .flowFont(.callout, weight: isSelected ? .semibold : .regular)
            .lineLimit(1)
          if let detail = item.detail {
            Text(detail.uiLocalized).flowFont(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
        }
        Spacer(minLength: 6)
        ForEach(item.symbols, id: \.self) { symbol in
          Image(systemName: symbol).flowFont(.caption).foregroundStyle(theme.accent)
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(isHighlighted ? theme.accent.opacity(0.14) : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { if $0 { highlighted = item.id } }
    .accessibilityLabel([item.title.uiLocalized, item.detail?.uiLocalized].compactMap { $0 }.joined(separator: ", "))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}
