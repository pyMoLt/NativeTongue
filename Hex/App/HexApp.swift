import ComposableArchitecture
import Inject
import AppKit
import SwiftUI

@main
struct HexApp: App {
	static let appStore = Store(initialState: AppFeature.State()) {
		AppFeature()
	} withDependencies: {
		if isTesting {
			$0.defaultFileStorage = .inMemory
		}
	}

	@NSApplicationDelegateAdaptor(HexAppDelegate.self) var appDelegate

	init() {
		// A guard instance (started when a GPU power target is first set) waits for the app to
		// end, removes the target and exits here, before any window or menu bar item exists.
		GPUPowerGuard.runIfRequested()
	}

	var body: some Scene {
		// The menu bar item is managed by StatusItemController (AppKit NSStatusItem +
		// NSPopover) so left-click panel, right-click native menu, global panel shortcut,
		// and drag-and-drop onto the menu bar icon all work natively without MenuBarExtra quirks.
		Settings {
			EmptyView()
		}
		.commands {
			CommandGroup(replacing: .appSettings) {
				Button("Settings…") {
					appDelegate.presentSettingsView()
				}
				.keyboardShortcut(",")
			}

			CommandGroup(replacing: .help) {}
		}
	}
}
