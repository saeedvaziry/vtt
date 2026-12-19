import AppKit
import Observation
import SwiftUI
import VTTCore

@main
@MainActor
final class VTTApp: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let controller = AppController(bundle: .main)
    private let preferences = SettingsNavigation()
    private lazy var updater = AppUpdater(bundle: .main)
    private lazy var hud = HUDPanel(controller: controller)
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?
    private var lastStatus: MenuStatus?
    private var pasteTarget: NSRunningApplication?
    private var escapeMonitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = VTTApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = updater
        controller.bootstrap()
        installCommands()
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        popover.behavior = .transient
        let content = StatusPopover(
            controller: controller,
            toggleDictation: { [weak self] in self?.toggleDictation() },
            settings: { [weak self] in self?.showSettings($0) },
            setup: { [weak self] in self?.showSetup() }
        )
        .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
            // Permissions, downloads and history can change while the popover is open.
            guard let self, size.height > 0, popover.contentSize != size else { return }
            popover.contentSize = size
        }
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = host
        popover.contentSize = host.sizeThatFits(in: NSSize(width: 350, height: 600))
        observePresentation()
        observeWorkspaceEvents()

        Task {
            // bootstrap starts its own asynchronous scan. Wait for a complete inventory
            // before deciding that a returning user needs setup.
            await controller.refreshInstalledModels()
            if !controller.permissions.allGranted || !controller.isSelectedModelInstalled {
                showSetup()
            }
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        hud.restoreIfNeeded()
    }

    private func observeWorkspaceEvents() {
        let center = NSWorkspace.shared.notificationCenter
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hud.restoreIfNeeded(rebuildHost: true) }
        }
        let space = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hud.restoreIfNeeded() }
        }
        workspaceObservers = [wake, space]
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller.refreshPermissions()
    }

    private func observePresentation() {
        let (status, phase, showIdle) = withObservationTracking {
            (MenuStatus(controller), controller.phase, controller.settings.showHUDWhenIdle)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePresentation() }
        }
        if status != lastStatus {
            let label = "VTT — \(status.title)"
            item.button?.image = status.icon.image(size: 17, description: label)
            item.button?.toolTip = label
            lastStatus = status
        }
        hud.present(phase, showIdle: showIdle)
        if !phase.isListening {
            for monitor in escapeMonitors { NSEvent.removeMonitor(monitor) }
            escapeMonitors.removeAll()
            if !popover.isShown { pasteTarget = nil }
        }
    }

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            if let front = NSWorkspace.shared.frontmostApplication, front != .current {
                pasteTarget = front
            } else if !controller.phase.isListening {
                pasteTarget = nil
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func toggleDictation() {
        popover.close()
        if let pasteTarget, !pasteTarget.isTerminated, !pasteTarget.isActive {
            pasteTarget.activate()
        }
        controller.toggleManualDictation()
        guard controller.phase.isListening, escapeMonitors.isEmpty else { return }
        // The core event tap handles Escape for hotkey sessions only.
        let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.controller.cancelDictation() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.controller.cancelDictation()
            return nil
        }
        escapeMonitors = [global, local].compactMap { $0 }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates) {
            return updater.canCheckForUpdates
        }
        return true
    }

    @objc private func checkForUpdates() {
        updater.checkForUpdates()
    }

    @objc private func openSettings() {
        showSettings(preferences.section)
    }

    private func showSettings(_ section: SettingsSection) {
        preferences.section = section
        if settingsWindow == nil {
            settingsWindow = AppWindows.settings(controller: controller, navigation: preferences, updater: updater)
            settingsWindow?.setFrameAutosaveName("VTT Settings")
        }
        bringForward(settingsWindow)
    }

    private func showSetup() {
        if setupWindow == nil {
            setupWindow = AppWindows.setup(controller: controller) { [weak self] in
                self?.setupWindow?.close()
            }
        }
        bringForward(setupWindow)
    }

    private func bringForward(_ window: NSWindow?) {
        popover.close()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func installCommands() {
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let child = NSMenu(title: title)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
            return child
        }
        let app = submenu("VTT")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Quit VTT", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = submenu("Edit")
        for (title, key, action) in [("Undo", "z", "undo:"), ("Redo", "Z", "redo:"),
                                     ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
                                     ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let window = submenu("Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
    }
}
