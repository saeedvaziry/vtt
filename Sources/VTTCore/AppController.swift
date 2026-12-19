import AppKit
import Foundation
import Observation
import ServiceManagement

public enum DictationPhase: Equatable, Sendable {
    case idle
    case listening(locked: Bool)
    case transcribing
    case done(text: String)
    case cancelled
    case error(String)

    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .idle: return false
        default: return true
        }
    }
}

public struct TranscriptHistoryEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let text: String
    public let modelName: String
    public let durationMs: Double
    public let inferenceMs: Double
    public let usedStreaming: Bool
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        text: String,
        modelName: String,
        durationMs: Double,
        inferenceMs: Double,
        usedStreaming: Bool,
        timestamp: Date = .now
    ) {
        self.id = id
        self.text = text
        self.modelName = modelName
        self.durationMs = durationMs
        self.inferenceMs = inferenceMs
        self.usedStreaming = usedStreaming
        self.timestamp = timestamp
    }
}

/// Single-source-of-truth controller for the VTT macOS app.
/// All UI views (floating equalizer HUD, menu bar, settings, onboarding) bind to this object.
@MainActor
@Observable
public final class AppController {
    public var settings: AppSettings {
        didSet {
            settings.save()
            applySettingsSideEffects(previous: oldValue)
        }
    }

    // Live dictation state
    public private(set) var phase: DictationPhase = .idle
    public private(set) var liveTranscript: String = ""
    public private(set) var levels: AudioLevelSnapshot = .silent
    public private(set) var history: [TranscriptHistoryEntry] = []
    public private(set) var lastDurationMs: Double = 0
    public private(set) var lastInferenceMs: Double = 0
    public private(set) var recordingElapsed: TimeInterval = 0

    // Model & download state
    public private(set) var installedModels: Set<TranscriptionModelId> = []
    public private(set) var activeDownloads: [TranscriptionModelId: DownloadProgress] = [:]
    public private(set) var isLoadingModel: Bool = false
    public private(set) var loadedModelID: TranscriptionModelId? = nil
    public private(set) var activeBackend: String? = nil
    public private(set) var modelError: String? = nil
    public private(set) var diskUsageBytes: UInt64 = 0

    // Hardware & permissions
    public private(set) var permissions: PermissionStatus = Permissions.current()
    public private(set) var microphones: [AudioInputDevice] = []
    public private(set) var hotkeyActive: Bool = false

    // Internal services
    public let soundPlayer: SoundPlayer
    private let audioCapture = AudioCapture()
    private let hotkeyMonitor = HotkeyMonitor()
    private let engine = TranscriptionEngine()
    private let downloader = ModelDownloader.shared

    private var idleResetTask: Task<Void, Never>?
    private var warmUnloadTask: Task<Void, Never>?
    private var elapsedTimerTask: Task<Void, Never>?
    private var permissionPollTask: Task<Void, Never>?
    private var recordingStartDate: Date?
    private var isBootstrapped = false

    public var currentModelDefinition: ModelDefinition {
        ModelCatalog.definition(for: settings.selectedModel)
    }

    public var isSelectedModelInstalled: Bool {
        installedModels.contains(settings.selectedModel)
    }

    public var isSelectedModelLoaded: Bool {
        loadedModelID == settings.selectedModel
    }

    public var availableLanguagesForSelectedModel: [LanguageChoice] {
        let codes = ModelCatalog.menuOrder(currentModelDefinition.languageChoices)
        return codes.map { LanguageChoice(code: $0, name: ModelCatalog.languageName($0)) }
    }

    public var pickerModels: [PickerModelEntry] {
        ModelCatalog.pickerModels(for: settings.language)
    }

    public var diskUsageLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(diskUsageBytes), countStyle: .file)
    }

    /// Lock-light real-time audio spectrum snapshot for 60–120 Hz HUD rendering (no @Observable diff overhead).
    public func currentAudioLevels() -> AudioLevelSnapshot {
        audioCapture.currentLevels()
    }

    public init(bundle: Bundle = .main) {
        self.settings = AppSettings.load()
        self.soundPlayer = SoundPlayer(bundle: bundle)
    }

    public func bootstrap() {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        soundPlayer.preload(soundSet: settings.soundSet)
        refreshMicrophones()
        refreshPermissions()

        audioCapture.onSamples = { [weak self] samples in
            guard let self else { return }
            self.engine.feedStream(samples) { [weak self] partial in
                Task { @MainActor [weak self] in
                    guard let self, self.phase.isListening else { return }
                    self.liveTranscript = partial
                }
            }
        }

        // Avoid spamming @Observable on the main actor at 100+ Hz; the HUD polls
        // `currentAudioLevels()` directly on every display frame (60–120 Hz ProMotion).
        audioCapture.onLevels = nil

        hotkeyMonitor.hotkey = settings.hotkey
        hotkeyMonitor.doubleTapLock = settings.doubleTapLock
        hotkeyMonitor.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleHotkey(event)
            }
        }

        startHotkeyIfPossible()

        Task {
            await refreshInstalledModels()
            if installedModels.contains(settings.selectedModel) {
                await ensureModelLoaded(settings.selectedModel)
            }
        }

        startPermissionMonitor()
    }

    // MARK: - Permissions & Hardware

    public func refreshPermissions() {
        permissions = Permissions.current()
        startHotkeyIfPossible()
    }

    public func requestMicrophonePermission() async {
        _ = await Permissions.requestMicrophone()
        refreshPermissions()
    }

    public func requestAccessibilityPermission() {
        _ = Permissions.requestAccessibility(prompt: true)
        refreshPermissions()
    }

    public func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
    }

    public func openMicrophoneSettings() {
        Permissions.openMicrophoneSettings()
    }

    public func refreshMicrophones() {
        microphones = AudioCapture.availableInputDevices()
    }

    private func startHotkeyIfPossible() {
        if permissions.accessibilityGranted {
            hotkeyActive = hotkeyMonitor.start()
        } else {
            hotkeyMonitor.stop()
            hotkeyActive = false
        }
    }

    private func startPermissionMonitor() {
        permissionPollTask?.cancel()
        permissionPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let updated = Permissions.current()
                if updated != self.permissions {
                    self.permissions = updated
                    self.startHotkeyIfPossible()
                }
            }
        }
    }

    // MARK: - Dictation Flow

    public func toggleManualDictation() {
        switch phase {
        case .listening:
            stopDictation()
        case .transcribing:
            break
        default:
            startDictation(locked: true)
        }
    }

    public func cancelDictation() {
        guard phase.isListening else { return }
        audioCapture.stop()
        engine.cancelStream()
        stopElapsedTimer()
        levels = .silent
        liveTranscript = ""
        soundPlayer.play(.cancel, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)
        phase = .cancelled
        scheduleIdleReset(after: .milliseconds(900))
    }

    private func handleHotkey(_ event: HotkeyEvent) {
        switch event {
        case .pressStart:
            startDictation(locked: false)
        case .lockToggleStart:
            if case .listening = phase {
                phase = .listening(locked: true)
            } else {
                startDictation(locked: true)
            }
        case .releaseStop:
            if case .listening = phase {
                stopDictation()
            }
        case .cancel:
            cancelDictation()
        }
    }

    private func startDictation(locked: Bool) {
        guard !phase.isListening, phase != .transcribing else { return }
        idleResetTask?.cancel()
        warmUnloadTask?.cancel()

        guard permissions.microphoneGranted else {
            phase = .error("Microphone permission required")
            soundPlayer.play(.error, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)
            scheduleIdleReset(after: .seconds(2.5))
            return
        }

        guard installedModels.contains(settings.selectedModel) else {
            phase = .error("Download \(currentModelDefinition.name) first")
            soundPlayer.play(.error, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)
            scheduleIdleReset(after: .seconds(2.5))
            return
        }

        liveTranscript = ""
        recordingElapsed = 0
        recordingStartDate = .now
        phase = .listening(locked: locked)
        soundPlayer.play(.start, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)

        do {
            try audioCapture.start(deviceUID: settings.selectedMicrophoneUID)
            startElapsedTimer()
        } catch {
            phase = .error(error.localizedDescription)
            soundPlayer.play(.error, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)
            scheduleIdleReset(after: .seconds(2.5))
            return
        }

        let modelID = settings.selectedModel
        let language = currentModelDefinition.resolvedLanguage(for: settings.language)
        let vocab = settings.customVocabulary

        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.loadedModelID != modelID {
                await self.ensureModelLoaded(modelID)
            }
            if self.phase.isListening {
                _ = self.engine.beginStream(language: language, vocabulary: vocab)
            }
        }
    }

    private func stopDictation() {
        guard phase.isListening else { return }
        stopElapsedTimer()
        let samples = audioCapture.stop()
        levels = .silent
        soundPlayer.play(.stop, soundSet: settings.soundSet, volume: settings.soundVolume, enabled: settings.soundsEnabled)
        phase = .transcribing

        let modelID = settings.selectedModel
        let modelDef = ModelCatalog.definition(for: modelID)
        let language = modelDef.resolvedLanguage(for: settings.language)
        let vocab = settings.customVocabulary
        let useVAD = settings.useVAD
        let restoreClipboard = settings.restoreClipboardAfterPaste

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if self.loadedModelID != modelID {
                    await self.ensureModelLoaded(modelID)
                }
                let result = try await self.engine.finish(
                    fullAudio: samples,
                    language: language,
                    vocabulary: vocab,
                    useVAD: useVAD
                )
                self.lastDurationMs = result.durationMs
                self.lastInferenceMs = result.inferenceMs

                if result.text.isEmpty {
                    self.liveTranscript = ""
                    self.phase = .idle
                    self.scheduleWarmUnload()
                    return
                }

                self.liveTranscript = result.text
                TextInjector.inject(result.text, restoreClipboard: restoreClipboard)
                self.soundPlayer.play(.done, soundSet: self.settings.soundSet, volume: self.settings.soundVolume, enabled: self.settings.soundsEnabled)

                let entry = TranscriptHistoryEntry(
                    text: result.text,
                    modelName: modelDef.name,
                    durationMs: result.durationMs,
                    inferenceMs: result.inferenceMs,
                    usedStreaming: result.usedStreaming
                )
                self.history.insert(entry, at: 0)
                if self.history.count > 25 {
                    self.history.removeLast(self.history.count - 25)
                }

                self.phase = .idle
                self.scheduleWarmUnload()
            } catch {
                self.soundPlayer.play(.error, soundSet: self.settings.soundSet, volume: self.settings.soundVolume, enabled: self.settings.soundsEnabled)
                self.phase = .error(error.localizedDescription)
                self.scheduleIdleReset(after: .seconds(2.5))
            }
        }
    }

    // MARK: - Model Management

    public func refreshInstalledModels() async {
        installedModels = await downloader.installedModelIds()
        diskUsageBytes = await downloader.totalDiskUsageBytes()
    }

    public func selectModel(_ id: TranscriptionModelId) {
        let def = ModelCatalog.definition(for: id)
        var updated = settings
        updated.selectedModel = id
        updated.language = def.resolvedLanguage(for: updated.language)
        settings = updated

        Task {
            if installedModels.contains(id) {
                await ensureModelLoaded(id)
            }
        }
    }

    public func downloadAndSelectModel(_ id: TranscriptionModelId) {
        downloadModel(id, selectWhenDone: true)
    }

    public func downloadModel(_ id: TranscriptionModelId, selectWhenDone: Bool = false) {
        guard activeDownloads[id] == nil else { return }
        let def = ModelCatalog.definition(for: id)
        modelError = nil

        activeDownloads[id] = DownloadProgress(bytesWritten: 0, totalBytes: Int64(def.artifact.bytes), phase: .downloading)

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                // Download Silero VAD v6.2 alongside any model (~1.2 MB).
                if await !self.downloader.isInstalled(ModelCatalog.speechDetectorArtifact) {
                    _ = try? await self.downloader.download(ModelCatalog.speechDetectorArtifact) { _ in }
                }

                _ = try await self.downloader.download(def.artifact) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.activeDownloads[id] = progress
                    }
                }
                self.activeDownloads[id] = nil
                await self.refreshInstalledModels()
                if selectWhenDone || self.settings.selectedModel == id {
                    self.selectModel(id)
                }
            } catch is CancellationError {
                self.activeDownloads[id] = nil
            } catch {
                self.activeDownloads[id] = DownloadProgress(
                    bytesWritten: 0,
                    totalBytes: Int64(def.artifact.bytes),
                    phase: .failed(error.localizedDescription)
                )
                self.modelError = error.localizedDescription
            }
        }
    }

    public func cancelDownload(_ id: TranscriptionModelId) {
        let def = ModelCatalog.definition(for: id)
        activeDownloads[id] = nil
        Task {
            await downloader.cancel(def.artifact)
        }
    }

    public func deleteModel(_ id: TranscriptionModelId) {
        let def = ModelCatalog.definition(for: id)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.loadedModelID == id {
                await self.engine.unloadModel()
                self.loadedModelID = nil
                self.activeBackend = nil
            }
            try? await self.downloader.delete(def.artifact)
            await self.refreshInstalledModels()
        }
    }

    public func ensureModelLoaded(_ id: TranscriptionModelId) async {
        let def = ModelCatalog.definition(for: id)
        let modelURL = await downloader.localURL(for: def.artifact)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            return
        }
        let vadURL = await downloader.localURL(for: ModelCatalog.speechDetectorArtifact)
        isLoadingModel = true
        modelError = nil
        defer { isLoadingModel = false }

        do {
            try await engine.loadModel(id: id, modelURL: modelURL, vadURL: vadURL)
            loadedModelID = id
            activeBackend = engine.activeBackend
            scheduleWarmUnload()
        } catch {
            modelError = error.localizedDescription
        }
    }

    public func auditionSoundSet(_ set: SoundSet) {
        soundPlayer.audition(soundSet: set, volume: settings.soundVolume)
    }

    public func copyHistoryEntry(_ entry: TranscriptHistoryEntry) {
        TextInjector.copyToClipboard(entry.text)
    }

    public func clearHistory() {
        history.removeAll()
    }

    public func quit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Private Helpers

    private func applySettingsSideEffects(previous: AppSettings) {
        if previous.hotkey != settings.hotkey {
            hotkeyMonitor.hotkey = settings.hotkey
        }
        if previous.doubleTapLock != settings.doubleTapLock {
            hotkeyMonitor.doubleTapLock = settings.doubleTapLock
        }
        if previous.soundSet != settings.soundSet {
            soundPlayer.preload(soundSet: settings.soundSet)
        }
        if previous.launchAtLogin != settings.launchAtLogin {
            applyLaunchAtLogin(settings.launchAtLogin)
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Silently ignore when running unsigned or outside /Applications during dev.
        }
    }

    private func scheduleIdleReset(after delay: Duration) {
        idleResetTask?.cancel()
        idleResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if !self.phase.isListening && self.phase != .transcribing {
                self.phase = .idle
            }
        }
    }

    private func scheduleWarmUnload() {
        warmUnloadTask?.cancel()
        let seconds = settings.keepModelWarmSeconds
        guard seconds > 0 else { return }
        warmUnloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if self.phase == .idle {
                await self.engine.unloadModel()
                self.loadedModelID = nil
                self.activeBackend = nil
            }
        }
    }

    private func startElapsedTimer() {
        elapsedTimerTask?.cancel()
        elapsedTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let start = self.recordingStartDate, self.phase.isListening else { return }
                self.recordingElapsed = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimerTask?.cancel()
        elapsedTimerTask = nil
        recordingStartDate = nil
    }
}
