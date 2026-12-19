import SwiftUI
import VTTCore

struct AudioSettings: View {
    @Bindable var controller: AppController

    var body: some View {
        SettingsScroll {
            PreferenceGroup {
                PreferenceRow(title: "Microphone") {
                    microphone
                    Button("Refresh microphones", orbit: .refresh, action: controller.refreshMicrophones)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .help("Refresh microphones")
                }
                Divider()
                PreferenceToggle(title: "Skip silence with Silero VAD",
                                 detail: "Ignore quiet stretches between words.",
                                 isOn: $controller.settings.useVAD)
                Divider()
                PreferenceRow(title: "Keep model warm",
                              detail: "Keep the model in memory for faster starts.") {
                    Picker("Keep model warm", selection: $controller.settings.keepModelWarmSeconds) {
                        Text("1 minute").tag(60.0)
                        Text("5 minutes").tag(300.0)
                        Text("15 minutes").tag(900.0)
                        Text("30 minutes").tag(1800.0)
                        Text("1 hour").tag(3600.0)
                        Text("Always").tag(0.0)
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }
            }
            VocabularyEditor(words: $controller.settings.customVocabulary)
        }
        .onAppear { controller.refreshMicrophones() }
    }

    private var microphone: some View {
        Picker("Microphone", selection: $controller.settings.selectedMicrophoneUID) {
            Text("System Default").tag(nil as String?)
            if let uid = controller.settings.selectedMicrophoneUID,
               !controller.microphones.contains(where: { $0.uid == uid }) {
                Text("Unavailable microphone").tag(Optional(uid))
            }
            ForEach(controller.microphones) { device in
                Text(device.isDefault ? "\(device.name) (Default)" : device.name).tag(Optional(device.uid))
            }
        }
        .labelsHidden()
        .frame(maxWidth: 285)
        .disabled(controller.phase.isListening)
    }
}

private struct VocabularyEditor: View {
    @Binding var words: [String]
    @State private var draft = ""
    @FocusState private var editing: Bool

    private var term: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool { words.contains { $0.localizedCaseInsensitiveCompare(term) == .orderedSame } }

    var body: some View {
        PreferenceGroup(title: "Custom vocabulary") {
            Text("Add names, phrases, and technical terms for models that support vocabulary hints.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            HStack(spacing: 10) {
                TextField("Word or phrase", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .onSubmit(add)
                Button("Add", orbit: .plus, action: add)
                    .buttonStyle(.glass)
                    .disabled(term.isEmpty || duplicate)
            }
            .padding(.vertical, 13)
            if duplicate {
                Text("This term is already in your vocabulary.")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            ForEach(words.indices, id: \.self) { index in
                Divider()
                HStack {
                    Text(words[index]).textSelection(.enabled)
                    Spacer()
                    Button("Remove \(words[index])", orbit: .minusCircle) {
                        words.remove(at: index)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Remove from vocabulary")
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func add() {
        guard !term.isEmpty && !duplicate else { return }
        words.append(term)
        draft = ""
        editing = true
    }
}
