import SwiftUI
import VTTCore

struct HistorySettings: View {
    let controller: AppController

    var body: some View {
        if controller.history.isEmpty {
            ContentUnavailableView {
                Label("No dictations yet", orbit: .waveform, size: 36)
            } description: {
                Text("Hold \(controller.settings.hotkey.shortSymbol) to speak. Your last 25 dictations stay here until you quit VTT.")
                    .frame(maxWidth: 315)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            SettingsScroll {
                HStack {
                    Text("The last 25 dictations clear when you quit VTT.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    ClearHistoryButton(controller: controller)
                }
                ForEach(controller.history) { entry in
                    PreferenceGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(entry.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TranscriptCopyButton(controller: controller, entry: entry)
                            }
                            Text(entry.text)
                                .textSelection(.enabled)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Divider()
                            HStack(spacing: 9) {
                                Text(entry.modelName)
                                if entry.usedStreaming { Tag(text: "Streaming") }
                                Spacer(minLength: 0)
                                Label(time(entry.durationMs), orbit: .microphone, size: 13)
                                    .help("Audio duration")
                                Label(time(entry.inferenceMs), orbit: .zap, size: 13)
                                    .help("Inference time")
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
        }
    }

    private func time(_ milliseconds: Double) -> String {
        if milliseconds < 1000 { return String(format: "%.0f ms", milliseconds) }
        return String(format: "%.2f s", milliseconds / 1000)
    }
}

struct TranscriptCopyButton: View {
    let controller: AppController
    let entry: TranscriptHistoryEntry
    var preview = false
    @State private var copied = false
    @State private var hovered = false

    var body: some View {
        Button {
            controller.copyHistoryEntry(entry)
            copied = true
        } label: {
            HStack(spacing: 8) {
                if preview {
                    Text(entry.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                OrbitIcon(copied ? .check : .copy)
                    .foregroundStyle(copied ? Color.green : .secondary)
                if !preview {
                    Text(copied ? "Copied" : "Copy").font(.callout)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(copied ? "Copied" : "Copy dictation")
        .accessibilityValue(preview ? entry.text : "")
        .help(copied ? "Copied" : "Copy to clipboard")
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            copied = false
        }
    }
}

private struct ClearHistoryButton: View {
    let controller: AppController
    @State private var confirming = false

    var body: some View {
        Button("Clear All…", orbit: .trash, role: .destructive) { confirming = true }
            .controlSize(.small)
            .alert("Clear all dictations?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Clear All", role: .destructive, action: controller.clearHistory)
            } message: {
                Text("This removes all transcripts from this session. You can’t undo this action.")
            }
    }
}
