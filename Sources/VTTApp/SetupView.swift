import SwiftUI
import VTTCore

struct SetupView: View {
    let controller: AppController
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var complete: Bool {
        controller.permissions.allGranted && controller.isSelectedModelInstalled
    }

    var body: some View {
        VStack(spacing: 0) {
            AppMark(size: 68)
                .padding(.top, 14)
                .padding(.bottom, 5)
            Text(complete ? "You’re ready to dictate" : "Set up VTT")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Speech is transcribed locally on your Mac.")
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PermissionRows(controller: controller, numbered: true)
                    Divider()
                    modelRow
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .padding(.horizontal, 23)
                .padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 5) {
                Text("Hold")
                Keycap(hotkey: controller.settings.hotkey)
                Text("to speak, then release to paste.")
            }
            .font(.callout)
            .padding(.vertical, 10)
            Button(action: close) {
                Text(closeTitle).frame(minWidth: 105)
            }
            .controlSize(.regular)
            .glassButton(prominent: complete)
            .keyboardShortcut(complete ? .defaultAction : .cancelAction)
            .padding(.bottom, 22)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: complete)
    }

    private var closeTitle: String {
        if complete { return "Done" }
        if controller.activeDownloads[controller.settings.selectedModel]?.inProgress == true {
            return "Continue in Background"
        }
        return "Skip for Now"
    }

    private var modelRow: some View {
        let model = controller.currentModelDefinition
        let installed = controller.isSelectedModelInstalled
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 11) {
                StepMark(number: 3, granted: installed)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.name).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                    Text(model.id == .defaultModel ? "Recommended · \(model.sizeLabel)" : model.sizeLabel)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if installed {
                    Text("Installed").font(.callout).foregroundStyle(.secondary)
                } else {
                    ModelDownload(controller: controller, model: model, prominent: controller.permissions.allGranted)
                }
            }
            if case .failed(let reason) = controller.activeDownloads[model.id]?.phase {
                InlineError(message: reason)
            }
        }
        .padding(.vertical, 13)
    }
}

struct PermissionRows: View {
    let controller: AppController
    var numbered = false
    @State private var askedForMicrophone = false
    @State private var askedForAccessibility = false

    var body: some View {
        permission(title: "Microphone", detail: "Capture your voice while dictating.",
                   number: 1, icon: .microphone, granted: controller.permissions.microphoneGranted,
                   asked: askedForMicrophone, request: {
            askedForMicrophone = true
            Task { await controller.requestMicrophonePermission() }
        }, open: controller.openMicrophoneSettings)
        Divider()
        permission(title: "Accessibility", detail: "Listen for the shortcut and paste text.",
                   number: 2, icon: .accessibility, granted: controller.permissions.accessibilityGranted,
                   asked: askedForAccessibility, request: {
            askedForAccessibility = true
            controller.requestAccessibilityPermission()
        }, open: controller.openAccessibilitySettings)
    }

    private func permission(title: String, detail: String, number: Int, icon: OrbitGlyph, granted: Bool,
                            asked: Bool, request: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        HStack(spacing: 11) {
            if numbered {
                StepMark(number: number, granted: granted)
            } else {
                OrbitIcon(icon, size: 16).foregroundStyle(.secondary).frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if granted {
                Button("Allowed", orbit: .check, action: open)
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("Open \(title) in System Settings")
            } else {
                Button(asked ? "Open Settings" : "Allow", action: asked ? open : request)
                    .glassButton(prominent: numbered && (number == 1 || controller.permissions.microphoneGranted))
                    .accessibilityLabel(asked ? "Open \(title) settings" : "Allow \(title) access")
                    .contextMenu { Button("Open System Settings", action: open) }
            }
        }
        .padding(.vertical, numbered ? 12 : 8)
    }
}

private struct StepMark: View {
    let number: Int
    let granted: Bool

    var body: some View {
        Group {
            if granted {
                OrbitIcon(.check)
            } else {
                Text("\(number)")
            }
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(width: 24, height: 24)
        .background(.primary.opacity(0.06), in: Circle())
        .accessibilityHidden(true)
    }
}
