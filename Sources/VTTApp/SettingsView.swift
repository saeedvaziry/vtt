import AppKit
import Observation
import SwiftUI
import VTTCore

enum SettingsSection: String, CaseIterable {
    case general = "General"
    case models = "Models"
    case audio = "Audio & Vocabulary"
    case sound = "Sound"
    case history = "History"

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }

    var icon: OrbitGlyph {
        switch self {
        case .general: .settings
        case .models: .cpu
        case .audio: .waveform
        case .sound: .volume
        case .history: .history
        }
    }
}

@MainActor @Observable
final class SettingsNavigation: NSObject, NSToolbarDelegate {
    var section: SettingsSection = .general {
        didSet { toolbar.selectedItemIdentifier = section.identifier }
    }

    @ObservationIgnored lazy var toolbar: NSToolbar = {
        let bar = NSToolbar(identifier: "VTT Settings")
        bar.delegate = self
        bar.displayMode = .iconAndLabel
        return bar
    }()

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        let tabs = SettingsSection.allCases.map { [$0.identifier] }
        return Array(tabs.joined(separator: [.space]))
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarSelectableItemIdentifiers(toolbar) + [.space]
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsSection.allCases.map(\.identifier)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let section = SettingsSection(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = section.rawValue
        // AppKit scales preference icons to a 32-point slot. Center the PDF inside it.
        item.image = section.icon.image(size: 32, inset: 5, description: section.rawValue)
        item.target = self
        item.action = #selector(selectSection(_:))
        return item
    }

    @objc private func selectSection(_ item: NSToolbarItem) {
        if let next = SettingsSection(rawValue: item.itemIdentifier.rawValue) {
            section = next
        }
    }
}

struct SettingsView: View {
    let controller: AppController
    let navigation: SettingsNavigation
    let updater: AppUpdater

    var body: some View {
        switch navigation.section {
        case .general: GeneralSettings(controller: controller, updater: updater)
        case .models: ModelSettings(controller: controller)
        case .audio: AudioSettings(controller: controller)
        case .sound: SoundSettings(controller: controller)
        case .history: HistorySettings(controller: controller)
        }
    }
}

struct SettingsScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct GeneralSettings: View {
    @Bindable var controller: AppController
    @Bindable var updater: AppUpdater

    var body: some View {
        SettingsScroll {
            PreferenceGroup(title: "Dictation") {
                PreferenceRow(title: "Hold to dictate", detail: "Release to paste. Esc cancels.") {
                    Picker("Hotkey", selection: $controller.settings.hotkey) {
                        ForEach(DictationHotkey.allCases) { key in
                            Text(key.displayName).tag(key)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 195)
                    .disabled(controller.phase.isListening)
                }
                Divider()
                PreferenceToggle(title: "Double-tap to dictate hands-free",
                                 isOn: $controller.settings.doubleTapLock)
                Divider()
                PreferenceToggle(title: "Restore clipboard after pasting",
                                 isOn: $controller.settings.restoreClipboardAfterPaste)
            }
            PreferenceGroup(title: "Display & startup") {
                PreferenceToggle(title: "Show HUD when idle", isOn: $controller.settings.showHUDWhenIdle)
                Divider()
                PreferenceToggle(title: "Launch at login", isOn: $controller.settings.launchAtLogin)
            }
            PreferenceGroup(title: "Permissions") {
                PermissionRows(controller: controller)
            }
            PreferenceGroup(title: "Updates") {
                PreferenceToggle(title: "Check for updates automatically",
                                 isOn: $updater.automaticallyChecksForUpdates)
                    .disabled(!updater.isConfigured)
                Divider()
                PreferenceRow(title: updater.currentVersionLabel) {
                    Button("Check for Updates…", action: updater.checkForUpdates)
                        .disabled(!updater.canCheckForUpdates)
                }
            }
            if controller.permissions.accessibilityGranted && !controller.hotkeyActive {
                HStack {
                    InlineError(message: "VTT couldn’t start the global shortcut.")
                    Spacer()
                    Button("Retry", action: controller.refreshPermissions)
                }
            }
        }
    }
}
