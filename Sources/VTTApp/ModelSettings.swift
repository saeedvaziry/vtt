import SwiftUI
import VTTCore

struct ModelSettings: View {
    @Bindable var controller: AppController
    @State private var search = ""
    @State private var deletion: ModelDefinition?

    private var results: [PickerModelEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return controller.pickerModels.filter { entry in
            query.isEmpty || entry.model.name.localizedCaseInsensitiveContains(query)
                || entry.model.languages.contains { ModelCatalog.languageName($0).localizedCaseInsensitiveContains(query) }
        }
    }

    private var language: String { controller.settings.language }
    private var current: ModelDefinition { controller.currentModelDefinition }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                filters
                if let error = controller.modelError {
                    InlineError(message: error).lineLimit(3).help(error)
                }
                if !current.supportsLanguage(language) {
                    let fallback = ModelCatalog.languageName(current.resolvedLanguage(for: language))
                    Text("\(current.name) uses \(fallback). Select a compatible model to apply the new language.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            let entries = results
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("No matching models", orbit: .search, size: 32)
                } description: {
                    Text("Try a different model name or language.")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rows(entries.filter(\.supportsSelectedLanguage))
                        let others = entries.filter { !$0.supportsSelectedLanguage }
                        if !others.isEmpty {
                            Text("Other languages")
                                .font(.headline)
                                .padding(.top, 18)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            Text("Selecting one of these models switches to its default language.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            rows(others)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 4)
                    .padding(.bottom, 20)
                }
                .id(language)
            }
            Divider()
            Text("\(controller.diskUsageLabel) on disk")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
        }
        .alert("Delete \(deletion?.name ?? "model")?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { model in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { controller.deleteModel(model.id) }
        } message: { model in
            Text("This frees \(model.sizeLabel) on this Mac. You’ll need to download the model again to use it.")
        }
    }

    private var filters: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                OrbitIcon(.search).foregroundStyle(.secondary)
                TextField("Search models", text: $search)
                    .textFieldStyle(.plain)
                    .onExitCommand { search = "" }
                if !search.isEmpty {
                    Button("Clear search", orbit: .xCircle) { search = "" }
                        .buttonStyle(.plain)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 9))
            Picker("Language", selection: $controller.settings.language) {
                ForEach(ModelCatalog.menuOrder(ModelCatalog.languages.map(\.code)), id: \.self) { code in
                    Text(ModelCatalog.languageName(code)).tag(code)
                }
            }
            .frame(width: 223)
            .disabled(controller.dictationInProgress)
        }
    }

    private func rows(_ entries: [PickerModelEntry]) -> some View {
        ForEach(entries) { entry in
            if entry.id != entries.first?.id { Divider() }
            ModelRow(controller: controller, entry: entry) { deletion = entry.model }
        }
    }
}

private struct ModelRow: View {
    let controller: AppController
    let entry: PickerModelEntry
    let delete: () -> Void

    private var model: ModelDefinition { entry.model }
    private var selected: Bool { model.id == controller.settings.selectedModel }
    private var installed: Bool { controller.installedModels.contains(model.id) }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(model.name).fontWeight(.medium)
                    if let recommendation = entry.recommendation {
                        Tag(text: recommendation.label)
                    } else if model.id == .defaultModel {
                        Tag(text: "Recommended for English")
                    }
                    if model.streams { Tag(text: "Streaming") }
                }
                metrics
            }
            Spacer(minLength: 0)
            actions
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.vertical, 12)
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            Text(model.sizeLabel)
            Text(model.realtime.replacingOccurrences(of: "x", with: "×"))
                .help("Transcription speed relative to real time")
                .accessibilityLabel("\(model.realtime) real time")
            Text(model.wordErrorRate.map { String(format: "%.2f%% WER", $0) } ?? "WER n/a")
                .help("Word error rate. Lower is better.")
            Text(languageSummary)
                .help(model.languages.map(ModelCatalog.languageName).joined(separator: ", "))
        }
        .foregroundStyle(.secondary)
        .font(.caption)
        .monospacedDigit()
    }

    private var languageSummary: String {
        if model.languages.contains("*") { return "All languages" }
        if model.languages.count == 1 { return "1 language · \(ModelCatalog.languageName(model.languages[0]))" }
        return "\(model.languages.count) languages"
    }

    @ViewBuilder
    private var actions: some View {
        if installed {
            HStack(spacing: 11) {
                if selected {
                    if controller.isLoadingModel {
                        ProgressView().controlSize(.small)
                    } else if !controller.isSelectedModelLoaded && controller.modelError != nil {
                        Button("Reload") { controller.selectModel(model.id) }
                    } else {
                        Label(controller.isSelectedModelLoaded ? "Loaded" : "Selected", orbit: .check, size: 13)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button("Select") { controller.selectModel(model.id) }
                }
                Button("Delete \(model.name)", orbit: .trash, role: .destructive, action: delete)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Delete \(model.name)…")
            }
            .disabled(controller.dictationInProgress || controller.isLoadingModel)
        } else {
            ModelDownload(controller: controller, model: model)
        }
    }
}

extension AppController {
    var dictationInProgress: Bool { phase.isListening || phase == .transcribing }
}
