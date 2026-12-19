import SwiftUI
import VTTCore

extension DownloadProgress {
    var inProgress: Bool {
        switch phase {
        case .downloading, .verifying: true
        case .failed, .completed: false
        }
    }
}

/// All three entry points use the same progress, cancellation and retry behavior.
/// The controller automatically loads a download if it is still the selected model.
struct ModelDownload: View {
    let controller: AppController
    let model: ModelDefinition
    var prominent = false

    var body: some View {
        if let progress = controller.activeDownloads[model.id] {
            switch progress.phase {
            case .downloading, .verifying:
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        if progress.phase == .verifying {
                            Text("Verifying…")
                            ProgressView().progressViewStyle(.linear)
                        } else {
                            Text(progress.fraction, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                            ProgressView(value: progress.fraction)
                                .progressViewStyle(.linear)
                                .accessibilityLabel("Downloading \(model.name)")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .frame(width: 88)
                    Button("Cancel download", orbit: .xCircle) {
                        controller.cancelDownload(model.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Cancel download")
                    .disabled(progress.phase == .verifying)
                }
            case .completed:
                Label("Downloaded", orbit: .checkCircle).foregroundStyle(.green)
            case .failed(let reason):
                Button("Retry", orbit: .refresh) {
                    // A failed download remains in activeDownloads until explicitly cleared.
                    controller.cancelDownload(model.id)
                    controller.downloadModel(model.id)
                }
                .glassButton(prominent: prominent)
                .help(reason)
            }
        } else {
            Button("Download", orbit: .download) {
                controller.downloadModel(model.id)
            }
            .glassButton(prominent: prominent)
            .help("Download \(model.name) (\(model.sizeLabel))")
        }
    }
}
