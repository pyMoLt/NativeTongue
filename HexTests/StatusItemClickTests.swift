import ComposableArchitecture
@testable import Hex
import HexCore
import XCTest

/// Menu bar icon: an open settings window comes to the front instead of the menu panel.
final class StatusItemClickTests: XCTestCase {
  func testVisibleWindowComesForwardInsteadOfThePanel() {
    XCTAssertTrue(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: true, windowMinimized: false))
  }

  func testWithoutAVisibleWindowThePanelOpens() {
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: false, windowMinimized: false))
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: false, windowVisible: true, windowMinimized: true))
  }

  func testAnOpenPanelClosesOnTheNextClick() {
    XCTAssertFalse(StatusItemController.bringsWindowForward(panelShown: true, windowVisible: true, windowMinimized: false))
  }

  /// Appearance → Icons: the menu bar and Dock icons follow the choice at once, without a restart.
  @MainActor
  func testIconChoicesApplyWithoutRestart() async throws {
    let settings = Shared(value: HexSettings())
    let state = AppFeature.State(hexSettings: settings, modelBootstrapState: Shared(value: ModelBootstrapState(isModelReady: true)))
    let store = Store(initialState: state) { EmptyReducer<AppFeature.State, AppFeature.Action>() }
    let controller = StatusItemController(store: store, openSettings: {})
    defer {
      controller.stop()
      NSApp.applicationIconImage = nil
    }
    XCTAssertEqual(controller.currentImageName, "MenuBarIdle")
    XCTAssertEqual(controller.currentAppIcon, .standard)
    let standardDockImage = NSApp.applicationIconImage?.tiffRepresentation

    settings.withLock {
      $0.appearance.menuBarIcon = .wave
      $0.appearance.appIcon = .bubble
    }
    for _ in 0..<50 where controller.currentImageName != "MenuBarWaveIdle" || controller.currentAppIcon != .bubble {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(controller.currentImageName, "MenuBarWaveIdle")
    XCTAssertEqual(controller.currentAppIcon, .bubble)
    // AppKit hands back its own copy of the Dock image (without a name), so compare the pixels.
    XCTAssertNotEqual(NSApp.applicationIconImage?.tiffRepresentation, standardDockImage, "the Dock shows the chosen icon")

    settings.withLock { $0.appearance.menuBarIcon = .standard; $0.appearance.appIcon = .standard }
    for _ in 0..<50 where controller.currentImageName != "MenuBarIdle" || controller.currentAppIcon != .standard {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(controller.currentImageName, "MenuBarIdle")
    XCTAssertEqual(controller.currentAppIcon, .standard)
  }
}
