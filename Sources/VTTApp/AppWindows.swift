import AppKit
import SwiftUI
import VTTCore

@MainActor
enum AppWindows {
    static func settings(controller: AppController, navigation: SettingsNavigation, updater: AppUpdater) -> NSWindow {
        let window = make("VTT Settings", resizable: true) {
            SettingsView(controller: controller, navigation: navigation, updater: updater)
        }
        window.toolbarStyle = .preference
        window.toolbar = navigation.toolbar
        navigation.toolbar.selectedItemIdentifier = navigation.section.identifier
        window.contentMinSize = NSSize(width: 560, height: 390)
        window.setContentSize(NSSize(width: 610, height: 540))
        window.center()
        return window
    }

    static func setup(controller: AppController, close: @escaping () -> Void) -> NSWindow {
        let window = make("VTT") { SetupView(controller: controller, close: close) }
        window.setContentSize(NSSize(width: 452, height: 452))
        window.center()
        return window
    }

    private static func make<Content: View>(_ title: String, resizable: Bool = false,
                                            @ViewBuilder content: () -> Content) -> NSWindow {
        // AppKit owns the titlebar, traffic lights, and toolbar above the hosting view.
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: content())
        host.sizingOptions = []
        window.contentViewController = host
        return window
    }
}
