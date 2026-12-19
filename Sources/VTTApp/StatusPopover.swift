import SwiftUI
import VTTCore

enum MenuStatus {
    case ready, listening, transcribing, finished, cancelled, error
    case permissions, needsModel, downloading, loading, shortcutUnavailable

    @MainActor
    init(_ controller: AppController) {
        switch controller.phase {
        case .listening: self = .listening
        case .transcribing: self = .transcribing
        case .done: self = .finished
        case .cancelled: self = .cancelled
        case .error: self = .error
        case .idle:
            if !controller.permissions.allGranted {
                self = .permissions
            } else if controller.activeDownloads.values.contains(where: \.inProgress) {
                self = .downloading
            } else if !controller.isSelectedModelInstalled {
                self = .needsModel
            } else if controller.isLoadingModel {
                self = .loading
            } else if !controller.hotkeyActive {
                self = .shortcutUnavailable
            } else {
                self = .ready
            }
        }
    }

    var icon: OrbitGlyph {
        switch self {
        case .ready: .waveform
        case .listening: .microphone
        case .transcribing: .more
        case .finished: .checkCircle
        case .cancelled: .xCircle
        case .error, .shortcutUnavailable: .alert
        case .permissions: .lock
        case .needsModel: .circleArrowDown
        case .downloading: .download
        case .loading: .hourglass
        }
    }

    var title: String {
        switch self {
        case .ready: "Ready to dictate"
        case .listening: "Listening"
        case .transcribing: "Transcribing…"
        case .finished: "Transcribed"
        case .cancelled: "Cancelled"
        case .error: "Dictation failed"
        case .permissions: "Access needed"
        case .needsModel: "Model needed"
        case .downloading: "Downloading model…"
        case .loading: "Loading model…"
        case .shortcutUnavailable: "Shortcut unavailable"
        }
    }

    var color: Color {
        switch self {
        case .ready, .finished: .green
        case .listening: .red
        case .error, .permissions, .needsModel, .shortcutUnavailable: .orange
        case .cancelled: .secondary
        default: .secondary
        }
    }
}

struct StatusPopover: View {
    let controller: AppController
    let toggleDictation: () -> Void
    let settings: (SettingsSection) -> Void
    let setup: () -> Void

    private var listening: Bool { controller.phase.isListening }
    private var ready: Bool {
        controller.permissions.allGranted && controller.isSelectedModelInstalled
            && controller.phase != .transcribing && !controller.isLoadingModel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !controller.permissions.allGranted && !listening {
                Button(action: setup) {
                    Label("Finish Setup…", orbit: .unlock, size: 16)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            } else if controller.isSelectedModelInstalled || listening {
                Button(action: toggleDictation) {
                    Label(listening ? "Stop Dictation" : "Start Dictation",
                          orbit: listening ? .stop : .microphone, size: 16)
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .disabled(!listening && !ready)
            }
            model
            if case .error(let message) = controller.phase {
                InlineError(message: message).lineLimit(3)
            } else if case .failed(let reason) = controller.activeDownloads[controller.settings.selectedModel]?.phase {
                InlineError(message: reason).lineLimit(3)
            }
            Divider()
            recent
            Divider()
            HStack {
                Button("Settings…", orbit: .settings) { settings(.general) }
                    .keyboardShortcut(",", modifiers: .command)
                Spacer()
                Button("Quit VTT", action: controller.quit)
                    .keyboardShortcut("q", modifiers: .command)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 350)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        let status = MenuStatus(controller)
        return HStack(spacing: 9) {
            AppMark(size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text("VTT").font(.headline)
                HStack(spacing: 5) {
                    Circle().fill(status.color).frame(width: 7, height: 7)
                    Text(status.title).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { settings(.general) } label: { Keycap(hotkey: controller.settings.hotkey) }
                .buttonStyle(.plain)
        }
    }

    private var backend: String {
        if controller.isLoadingModel { return "Loading…" }
        guard controller.isSelectedModelLoaded else { return "On disk" }
        guard let backend = controller.activeBackend, !backend.isEmpty else { return "Loaded" }
        return backend.lowercased() == "metal" ? "Metal" : backend
    }

    @ViewBuilder
    private var model: some View {
        let current = controller.currentModelDefinition
        if controller.isSelectedModelInstalled {
            Button {
                settings(.models)
            } label: {
                HStack(spacing: 7) {
                    OrbitIcon(.cpu).foregroundStyle(.secondary)
                    Text(current.name).lineLimit(1).fontWeight(.medium)
                    Spacer(minLength: 0)
                    if controller.isSelectedModelLoaded {
                        OrbitIcon(.check, size: 12).foregroundStyle(.secondary)
                    }
                    Text(backend).foregroundStyle(.secondary)
                    OrbitIcon(.chevronRight, size: 11).foregroundStyle(.tertiary)
                }
                .font(.callout)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(.primary.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(controller.isSelectedModelLoaded ? "\(current.name) loaded · \(backend)" : "Manage models")
        } else {
            HStack(spacing: 8) {
                Button {
                    settings(.models)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(current.name).fontWeight(.medium)
                        Text(current.id == .defaultModel ? "Default model · \(current.sizeLabel)" : current.sizeLabel)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Manage models")
                Spacer(minLength: 0)
                ModelDownload(controller: controller, model: current, prominent: controller.permissions.allGranted)
            }
            .padding(12)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 16))
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Recent dictations").font(.headline)
                Spacer()
                Button("View All") { settings(.history) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
            .padding(.bottom, 4)

            if controller.history.isEmpty {
                Text("Your last three dictations will appear here.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .padding(.vertical, 5)
            } else {
                ForEach(controller.history.prefix(3)) { entry in
                    TranscriptCopyButton(controller: controller, entry: entry, preview: true)
                }
            }
        }
    }
}
