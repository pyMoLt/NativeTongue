import ComposableArchitecture
import HexCore
import SwiftUI

/// Main window ("Flow" design): colour field over the whole window, a
/// floating glass sidebar with a gliding selection pill, pages on the field.
struct AppView: View {
  @Bindable var store: StoreOf<AppFeature>

  struct Item: Identifiable {
    let tab: AppFeature.ActiveTab
    let title: String
    let symbol: String
    var id: AppFeature.ActiveTab { tab }
  }

  /// Sidebar sections, ordered by topic: the overview, how you dictate, what processes it,
  /// how the text is shaped, what is kept, and the app itself.
  static let sections: [(title: String?, items: [Item])] = [
    (nil, [
      Item(tab: .dictation, title: "Overview", symbol: "mic.fill"),
    ]),
    ("Dictation", [
      Item(tab: .recording, title: "Recording", symbol: "keyboard"),
      Item(tab: .dictationBox, title: "Dictation Box", symbol: "text.below.photo"),
      Item(tab: .streaming, title: "Streaming", symbol: "dot.radiowaves.left.and.right"),
      Item(tab: .profiles, title: "Profiles", symbol: "person.2.crop.square.stack"),
    ]),
    ("Processing", [
      Item(tab: .models, title: "Models", symbol: "cpu"),
      Item(tab: .postProcessing, title: "Post-Processing", symbol: "sparkles"),
    ]),
    ("Text", [
      Item(tab: .commands, title: "Commands", symbol: "command"),
      Item(tab: .vocabulary, title: "Vocabulary", symbol: "character.book.closed"),
      Item(tab: .remappings, title: "Formatting", symbol: "textformat"),
    ]),
    ("Library", [
      Item(tab: .files, title: "Files", symbol: "waveform.badge.plus"),
      Item(tab: .history, title: "History", symbol: "clock"),
    ]),
    ("App", [
      Item(tab: .settings, title: "General", symbol: "gearshape"),
      Item(tab: .performance, title: "Performance", symbol: "gauge.with.dots.needle.67percent"),
      Item(tab: .appearance, title: "Appearance", symbol: "paintpalette"),
      Item(tab: .about, title: "About", symbol: "info.circle"),
    ]),
  ]

  /// Fixed sidebar state for snapshots, so rendering never reads or writes the app's defaults.
  var sidebarOverride: (width: Double, collapsed: Bool)?

  private var variant: Int {
    AppFeature.ActiveTab.allCases.firstIndex(of: store.activeTab) ?? 0
  }

  var body: some View {
    FlowShell(variant: variant, store: store, sidebarOverride: sidebarOverride) {
      // Pages switch instantly; the selection pill glides and the colour
      // field flows, so the change still feels continuous.
      detail
        .id(store.activeTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .modifier(FlowWindowMinimum())
    .flowThemed(store.hexSettings.appearance)
    .sheet(isPresented: Binding(
      get: { store.isOnboardingPresented },
      set: { store.send(.presentOnboarding($0)) }
    )) {
      OnboardingView(store: store)
        .flowThemed(store.hexSettings.appearance)
    }
    .task {
      if !store.hexSettings.hasCompletedV2Onboarding { store.send(.presentOnboarding(true)) }
    }
  }

  @ViewBuilder
  private var detail: some View {
    switch store.activeTab {
    case .dictation:
      DictationHomeView(store: store)
    case .profiles:
      ProfilesPageView(store: store)
    case .recording:
      RecordingPageView(
        store: store.scope(state: \.settings, action: \.settings),
        microphonePermission: store.microphonePermission
      )
    case .models:
      ModelsPageView(
        store: store.scope(state: \.settings.modelDownload, action: \.settings.modelDownload),
        idleUnloadMinutes: Binding(
          get: { store.hexSettings.idleUnloadMinutes },
          set: { store.send(.settings(.setIdleUnloadMinutes($0))) }
        ),
        whisperGapFill: Binding(
          get: { store.hexSettings.whisperGapFill },
          set: { store.send(.settings(.setWhisperGapFill($0))) }
        )
      )
    case .vocabulary:
      LexiconView(store: store.scope(state: \.lexicon, action: \.lexicon))
    case .commands:
      CommandsPageView(store: store.scope(state: \.settings, action: \.settings))
    case .dictationBox:
      BoxSettingsPageView(
        store: store.scope(state: \.settings, action: \.settings),
        openAppearance: { store.send(.setActiveTab(.appearance)) }
      )
    case .postProcessing:
      PostProcessingPageView(store: store.scope(state: \.settings, action: \.settings))
    case .streaming:
      StreamingPageView(
        store: store.scope(state: \.settings, action: \.settings),
        openModels: { store.send(.setActiveTab(.models)) }
      )
    case .files:
      FileTranscriptionView(store: store.scope(state: \.files, action: \.files))
    case .history:
      HistoryView(
        store: store.scope(state: \.history, action: \.history),
        settingsStore: store.scope(state: \.settings, action: \.settings)
      )
    case .settings:
      SettingsView(
        store: store.scope(state: \.settings, action: \.settings),
        microphonePermission: store.microphonePermission,
        accessibilityPermission: store.accessibilityPermission,
        inputMonitoringPermission: store.inputMonitoringPermission,
        actions: SettingsView.Actions(
          exportSettings: { store.send(.exportSettings) },
          importSettings: { store.send(.importSettings) },
          openModels: { store.send(.setActiveTab(.models)) },
          openPostProcessing: { store.send(.setActiveTab(.postProcessing)) },
          openHistory: { store.send(.setActiveTab(.history)) },
          deleteHistory: { range, kind in store.send(.history(.deleteHistory(range, kind))) },
          isBusy: store.transcription.isRecording || store.transcription.isTranscribing || store.transcription.isStreaming
        )
      )
    case .performance:
      PerformancePageView(store: store)
    case .appearance:
      AppearancePageView(store: store.scope(state: \.settings, action: \.settings))
    case .remappings:
      WordRemappingsView(store: store.scope(state: \.settings, action: \.settings))
    case .about:
      AboutView(store: store)
    }
  }
}

/// Colour field, sidebar and page. The sidebar width follows the user's drag without steps
/// (0 = standard): the labels fade out as it narrows, then only the icons remain, and released
/// near the edge it closes. It can be pulled back the same way.
private struct FlowShell<Detail: View>: View {
  let variant: Int
  @Bindable var store: StoreOf<AppFeature>
  let sidebarOverride: (width: Double, collapsed: Bool)?
  @ViewBuilder let detail: Detail
  @AppStorage("FlowSidebarWidth") private var sidebarWidth: Double = 0
  @AppStorage("FlowSidebarCollapsed") private var sidebarCollapsed = false
  @State private var pulling = false
  /// Width while a drag is under way; stored only when the drag ends.
  @State private var liveWidth: CGFloat?
  @Environment(\.flowTheme) private var theme

  var body: some View {
    let metrics = FlowSidebar.Metrics(scale: theme.textScale)
    let collapsed = sidebarOverride?.collapsed ?? sidebarCollapsed
    let width = liveWidth ?? metrics.shownWidth(sidebarOverride?.width ?? sidebarWidth)
    ZStack {
      FlowBackdrop(variant: variant)
      HStack(spacing: 0) {
        if !collapsed {
          FlowSidebar(store: store, width: width, compact: metrics.isCompact(width), labelOpacity: metrics.labelOpacity(width))
            .padding([.leading, .vertical], 10)
            .transition(.move(edge: .leading).combined(with: .opacity))
          FlowSidebarResizeHandle(width: $sidebarWidth, collapsed: $sidebarCollapsed, liveWidth: $liveWidth, metrics: metrics)
        }
        detail
      }
      .overlay(alignment: .leading) {
        // The zone stays while a pull is under way, so the drag goes on after the sidebar opens.
        if collapsed || pulling {
          FlowSidebarPullZone(width: $sidebarWidth, collapsed: $sidebarCollapsed, isDragging: $pulling, liveWidth: $liveWidth, metrics: metrics)
        }
      }
    }
    .animation(theme.animation(), value: collapsed)
    // ⌃⌘S closes and opens the sidebar, as in other Mac apps.
    .background {
      Button("Show or hide the sidebar") { sidebarCollapsed.toggle() }
        .keyboardShortcut("s", modifiers: [.control, .command])
        .hidden()
    }
  }
}

/// Smallest window content that still shows the sidebar and a page without
/// clipping; it grows with the text size, so the window cannot be narrowed
/// past the content (the hosting view reports it as the window minimum).
private struct FlowWindowMinimum: ViewModifier {
  @Environment(\.flowTheme) private var theme

  func body(content: Content) -> some View {
    let scale = theme.textScale
    let sidebar = FlowSidebar.width(for: scale) + 20
    let page = 2 * FlowMetrics.pagePadding + 560 * max(1, scale)
    content.frame(minWidth: max(880, sidebar + page), minHeight: max(620, 560 * max(1, scale)))
  }
}

/// Floating glass sidebar; the selection is a pill that glides to the clicked entry. Its width
/// follows the user's drag; the labels fade out as it narrows, then only the icons remain.
struct FlowSidebar: View {
  static func width(for scale: CGFloat) -> CGFloat { 216 * max(1, scale * 0.95) }

  /// Widths for dragging the sidebar edge, growing with the text size. The width follows the
  /// pointer without steps; only the labels and the closing depend on it.
  struct Metrics {
    let standard: CGFloat
    let maximum: CGFloat
    let iconsOnly: CGFloat
    /// Full labels from here on; between `labelsHidden` and this they fade.
    let labelsFull: CGFloat
    /// Narrower than this: icons only.
    let labelsHidden: CGFloat

    init(scale: CGFloat) {
      let s = max(1, scale)
      standard = FlowSidebar.width(for: scale)
      maximum = standard * 1.6
      iconsOnly = 52 * s
      labelsFull = 150 * s
      labelsHidden = 90 * s
    }

    /// The width to show for a stored value: 0 = standard, -1 (older stored value) = icons only,
    /// otherwise a share of the standard width, so the state survives a change of text size.
    func shownWidth(_ stored: Double) -> CGFloat {
      if stored < 0 { return iconsOnly }
      guard stored > 0, stored <= 2 else { return standard }
      return clamped(standard * CGFloat(stored))
    }

    /// The value to store for a shown width.
    func stored(_ width: CGFloat) -> Double {
      Double(clamped(width) / standard)
    }

    /// Any width between closing and the maximum; a drag shows exactly this.
    func clamped(_ width: CGFloat) -> CGFloat {
      min(max(width, 0), maximum)
    }

    /// Released narrower than this, the sidebar closes.
    var collapseBelow: CGFloat { iconsOnly * 0.6 }

    func isCompact(_ width: CGFloat) -> Bool { width < labelsHidden }

    /// Label opacity: 0 at `labelsHidden`, 1 at `labelsFull`.
    func labelOpacity(_ width: CGFloat) -> Double {
      Double(min(max((width - labelsHidden) / (labelsFull - labelsHidden), 0), 1))
    }
  }

  @Bindable var store: StoreOf<AppFeature>
  var width: CGFloat?
  var compact = false
  /// Fades the labels while the sidebar narrows towards icons only.
  var labelOpacity: Double = 1
  @Namespace private var namespace
  @Environment(\.flowTheme) private var theme

  var body: some View {
    VStack(alignment: compact ? .center : .leading, spacing: 0) {
      // A compact brand line, so every entry (down to About) fits without
      // scrolling at the default window size.
      brand
        .padding(.top, 12)
        .padding(.horizontal, compact ? 0 : 14)
        .padding(.bottom, 8)
      ScrollView {
        VStack(alignment: compact ? .center : .leading, spacing: 2) {
          ForEach(AppView.sections, id: \.title) { group in
            if let title = group.title {
              if compact {
                Divider().frame(width: 20).padding(.vertical, 8)
              } else {
                section(title)
              }
            }
            rows(group.items)
          }
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.bottom, 12)
      }
      .scrollIndicators(.never)
    }
    .frame(width: width ?? FlowSidebar.width(for: theme.textScale))
    .frame(maxHeight: .infinity, alignment: .top)
    // Only the selection pill glides; the page itself switches instantly.
    .animation(theme.animation(), value: store.activeTab)
    .flowSurface(RoundedRectangle(cornerRadius: FlowMetrics.sidebarRadius, style: .continuous))
  }

  private var brand: some View {
    HStack(spacing: 8) {
      Image("MenuBarIdle")
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .frame(width: 13 * theme.textScale, height: 13 * theme.textScale)
        .foregroundStyle(.white)
        .frame(width: 22 * theme.textScale, height: 22 * theme.textScale)
        .background(theme.accent, in: .rect(cornerRadius: 6, style: .continuous))
      if !compact {
        Text(AppBrand.name)
          .flowFont(.subheadline, weight: .semibold)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .opacity(labelOpacity)
        Spacer(minLength: 0)
      }
    }
    .frame(minHeight: 24)
    .help("\(AppBrand.name) · \(modeLabel) mode")
  }

  private var modeLabel: String {
    switch store.hexSettings.dictationMode {
    case .normal: "Normal"
    case .literal: "Literal"
    case .streaming: "Streaming"
    }
  }

  private func section(_ title: String) -> some View {
    Text(title.uiLocalized)
      .opacity(labelOpacity)
      .flowFont(size: 11, weight: .semibold)
      .foregroundStyle(.tertiary)
      .padding(.leading, 12)
      .padding(.top, 8)
      .padding(.bottom, 2)
      .accessibilityAddTraits(.isHeader)
  }

  private func rows(_ items: [AppView.Item]) -> some View {
    ForEach(items) { item in
      let selected = store.activeTab == item.tab
      Button {
        store.send(.setActiveTab(item.tab))
      } label: {
        HStack(spacing: 10) {
          Image(systemName: item.symbol)
            .flowFont(size: 13, weight: .medium)
            .foregroundStyle(selected ? theme.accent : .secondary)
            .frame(width: 20 * theme.textScale)
          if !compact {
            Text(item.title.uiLocalized)
              .flowFont(size: 13, weight: selected ? .semibold : .regular)
              .foregroundStyle(selected ? .primary : .secondary)
              .lineLimit(1)
              .opacity(labelOpacity)
            Spacer(minLength: 0)
          }
        }
        .padding(.horizontal, compact ? 8 : 10)
        .frame(minHeight: 27 * theme.textScale)
        .background {
          if selected {
            Capsule()
              .fill(theme.accent.opacity(0.16))
              .matchedGeometryEffect(id: "sidebar-selection", in: namespace)
          }
        }
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .help(compact ? item.title.uiLocalized : "")
      .accessibilityLabel(item.title.uiLocalized)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
  }
}

/// Thin line at the sidebar's edge: drag to resize, narrow to icons only or further to close it;
/// double-click restores the standard width.
private struct FlowSidebarResizeHandle: View {
  @Binding var width: Double
  @Binding var collapsed: Bool
  @Binding var liveWidth: CGFloat?
  let metrics: FlowSidebar.Metrics
  @Environment(\.flowTheme) private var theme
  @State private var isHovered = false
  @State private var dragStart: CGFloat?

  var body: some View {
    let active = isHovered || dragStart != nil
    ZStack {
      Color.clear
      Rectangle()
        .fill(active ? theme.accent.opacity(0.45) : Color.primary.opacity(0.08))
        .frame(width: active ? 2 : 1)
        .padding(.vertical, 22)
        .animation(.easeInOut(duration: 0.15), value: active)
    }
    .frame(width: 10)
    .frame(maxHeight: .infinity)
    .contentShape(Rectangle())
    .pointerStyle(.columnResize)
    .onHover { isHovered = $0 }
    .gesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { value in
          let start = dragStart ?? metrics.shownWidth(width)
          dragStart = start
          // The width follows the pointer exactly, also below icons only.
          var transaction = Transaction()
          transaction.disablesAnimations = true
          withTransaction(transaction) { liveWidth = metrics.clamped(start + value.translation.width) }
        }
        .onEnded { _ in
          let final = liveWidth ?? metrics.shownWidth(width)
          if final < metrics.collapseBelow {
            // The width before the drag comes back when the sidebar is opened again.
            withAnimation(theme.animation()) { collapsed = true }
          } else {
            width = metrics.stored(final)
          }
          liveWidth = nil
          dragStart = nil
        }
    )
    .onTapGesture(count: 2) {
      withAnimation(theme.animation()) { width = 0 }
    }
    .help("Drag to resize; narrower shows icons only, released at the edge it closes. Double-click: standard width. ⌃⌘S: close or open.")
    .accessibilityHidden(true)
  }
}

/// Edge of the window while the sidebar is closed: on hover a grip in the accent colour follows
/// the pointer; click or drag to bring the sidebar back.
private struct FlowSidebarPullZone: View {
  @Binding var width: Double
  @Binding var collapsed: Bool
  @Binding var isDragging: Bool
  @Binding var liveWidth: CGFloat?
  let metrics: FlowSidebar.Metrics
  @Environment(\.flowTheme) private var theme
  @State private var isHovered = false
  @State private var pointerY: CGFloat?
  @State private var height: CGFloat = 0
  private static let grip: CGFloat = 48
  /// Leaves the window buttons free.
  private static let topInset: CGFloat = 40

  private var gripOffset: CGFloat {
    guard let pointerY, height > Self.grip else { return 0 }
    let half = Self.grip / 2
    return min(max(pointerY, half), height - half) - height / 2
  }

  var body: some View {
    ZStack(alignment: .leading) {
      Color.clear
      if isHovered || isDragging {
        Capsule()
          .fill(theme.accent.opacity(0.6))
          .frame(width: 5, height: Self.grip)
          .padding(.leading, 3)
          .offset(y: gripOffset)
          .transition(.opacity)
      }
    }
    .frame(width: 14)
    .frame(maxHeight: .infinity)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    .padding(.top, Self.topInset)
    .contentShape(Rectangle())
    .pointerStyle(.columnResize(directions: .trailing))
    .onHover { hovering in withAnimation(.easeInOut(duration: 0.15)) { isHovered = hovering } }
    .onContinuousHover(coordinateSpace: .local) { phase in
      if case let .active(point) = phase { pointerY = point.y }
    }
    .gesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { value in
          var transaction = Transaction()
          transaction.disablesAnimations = true
          withTransaction(transaction) {
            // Grows from the edge with the pointer, without a jump to icons only.
            liveWidth = metrics.clamped(value.translation.width)
            if !isDragging {
              isDragging = true
              collapsed = false
            }
          }
        }
        .onEnded { _ in
          let final = liveWidth ?? 0
          if final < metrics.collapseBelow {
            withAnimation(theme.animation()) { collapsed = true }
          } else {
            width = metrics.stored(final)
          }
          liveWidth = nil
          isDragging = false
          isHovered = false
        }
    )
    .onTapGesture {
      withAnimation(theme.animation()) { collapsed = false }
    }
    .help("Show the sidebar (click or drag).")
    .accessibilityElement()
    .accessibilityLabel("Show the sidebar")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { collapsed = false }
  }
}
