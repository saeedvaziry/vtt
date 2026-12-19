import Foundation
import TranscribeCpp

public struct TranscriptionResult: Sendable, Equatable {
    public let text: String
    public let detectedLanguage: String?
    public let durationMs: Double
    public let inferenceMs: Double
    public let usedStreaming: Bool
}

public enum TranscriptionEngineError: LocalizedError, Sendable {
    case modelNotLoaded
    case modelNotInstalled(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotLoaded:
            return "No speech model is currently loaded."
        case .modelNotInstalled(let name):
            return "\(name) is not downloaded yet."
        }
    }
}

/// Thread-safe, Metal-accelerated local speech-to-text engine backed by `transcribe.cpp`.
/// Keeps the active model memory-mapped and warm; supports live streaming for Parakeet Unified English
/// and Nemotron 3.5 ASR, and Silero VAD v6.2 silence gating for all models.
public final class TranscriptionEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vtt.transcription-engine", qos: .userInteractive)

    private var loadedModelID: TranscriptionModelId?
    private var loadedModel: Model?
    private var loadedSession: Session?
    private var loadedVADModel: Model?
    private var loadedVADSession: VadSession?
    private var activeStream: TranscribeCpp.Stream?
    private var streamPendingBuffer: [Float] = []
    private let streamChunkSize = 3_200 // 200 ms @ 16 kHz for snappy live text

    public init() {}

    public var isModelLoaded: Bool {
        queue.sync { loadedModel != nil }
    }

    public var currentModelID: TranscriptionModelId? {
        queue.sync { loadedModelID }
    }

    public var activeBackend: String? {
        queue.sync { loadedModel?.backend }
    }

    public func loadModel(id: TranscriptionModelId, modelURL: URL, vadURL: URL?) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume()
                    return
                }
                do {
                    if self.loadedModelID == id && self.loadedModel != nil {
                        if self.loadedVADModel == nil, let vadURL, FileManager.default.fileExists(atPath: vadURL.path) {
                            let vadModel = try Model(path: vadURL.path, options: ModelOptions(backend: .cpu))
                            self.loadedVADModel = vadModel
                            self.loadedVADSession = try vadModel.vadSession()
                        }
                        cont.resume()
                        return
                    }

                    // Release previous model before loading the new one to keep memory light.
                    self.activeStream = nil
                    self.streamPendingBuffer.removeAll(keepingCapacity: false)
                    self.loadedSession = nil
                    self.loadedModel = nil
                    self.loadedModelID = nil

                    let model = try Model(path: modelURL.path, options: ModelOptions(backend: .auto))
                    let session = try model.session(SessionOptions(nThreads: 0, kvType: .auto, nCtx: 0))

                    self.loadedModel = model
                    self.loadedSession = session
                    self.loadedModelID = id

                    if self.loadedVADModel == nil, let vadURL, FileManager.default.fileExists(atPath: vadURL.path) {
                        if let vadModel = try? Model(path: vadURL.path, options: ModelOptions(backend: .cpu)),
                           let vadSession = try? vadModel.vadSession() {
                            self.loadedVADModel = vadModel
                            self.loadedVADSession = vadSession
                        }
                    }

                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func unloadModel() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [weak self] in
                self?.activeStream = nil
                self?.streamPendingBuffer.removeAll(keepingCapacity: false)
                self?.loadedSession = nil
                self?.loadedModel = nil
                self?.loadedModelID = nil
                cont.resume()
            }
        }
    }

    /// Starts streaming if the active model supports it (Parakeet Unified English, Nemotron 3.5 ASR).
    /// Returns true if streaming actually began.
    public func beginStream(language: String, vocabulary: [String]) -> Bool {
        queue.sync {
            guard let id = loadedModelID, let session = loadedSession else { return false }
            let def = ModelCatalog.definition(for: id)
            guard def.streams else { return false }

            activeStream = nil
            streamPendingBuffer.removeAll(keepingCapacity: true)

            let hint = def.runtimeLanguageHint(for: language)
            let options = RunOptions(
                task: .transcribe,
                timestamps: .none,
                language: hint,
                vocabulary: vocabulary
            )
            do {
                activeStream = try session.stream(options, StreamOptions(commitPolicy: .auto))
                return true
            } catch {
                activeStream = nil
                return false
            }
        }
    }

    public func feedStream(_ samples: [Float], onPartial: @escaping @Sendable (String) -> Void) {
        queue.async { [weak self] in
            guard let self, let stream = self.activeStream else { return }
            self.streamPendingBuffer.append(contentsOf: samples)
            guard self.streamPendingBuffer.count >= self.streamChunkSize else { return }
            let chunk = self.streamPendingBuffer
            self.streamPendingBuffer.removeAll(keepingCapacity: true)
            do {
                let update = try stream.feed(chunk)
                if update.resultChanged {
                    let display = stream.text.display.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !display.isEmpty {
                        onPartial(display)
                    }
                }
            } catch {
                // Stream failed mid-flight; batch fallback will transcribe full clip on stop.
                self.activeStream = nil
                self.streamPendingBuffer.removeAll(keepingCapacity: false)
            }
        }
    }

    public func cancelStream() {
        queue.async { [weak self] in
            if let stream = self?.activeStream {
                stream.reset()
            }
            self?.activeStream = nil
            self?.streamPendingBuffer.removeAll(keepingCapacity: false)
        }
    }

    /// Finishes the current dictation: finalizes active stream if present, otherwise runs batch decode
    /// with optional Silero VAD v6.2 silence gating so room noise never produces hallucinations.
    public func finish(
        fullAudio: [Float],
        language: String,
        vocabulary: [String],
        useVAD: Bool
    ) async throws -> TranscriptionResult {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<TranscriptionResult, Error>) in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: TranscriptionEngineError.modelNotLoaded)
                    return
                }
                let startClock = ContinuousClock.now
                let durationMs = Double(fullAudio.count) / 16.0

                // Drop tiny accidental taps (< 180 ms)
                guard fullAudio.count >= 2_880 else {
                    self.activeStream?.reset()
                    self.activeStream = nil
                    self.streamPendingBuffer.removeAll(keepingCapacity: false)
                    cont.resume(returning: TranscriptionResult(
                        text: "",
                        detectedLanguage: nil,
                        durationMs: durationMs,
                        inferenceMs: 0,
                        usedStreaming: false
                    ))
                    return
                }

                // Silence check via Silero VAD v6.2 if loaded and enabled
                if useVAD, let vad = self.loadedVADSession {
                    if let vadResult = try? vad.run(fullAudio), vadResult.segments.isEmpty {
                        self.activeStream?.reset()
                        self.activeStream = nil
                        self.streamPendingBuffer.removeAll(keepingCapacity: false)
                        let elapsed = Self.milliseconds(since: startClock)
                        cont.resume(returning: TranscriptionResult(
                            text: "",
                            detectedLanguage: nil,
                            durationMs: durationMs,
                            inferenceMs: elapsed,
                            usedStreaming: false
                        ))
                        return
                    }
                }

                // 1) Fast path: finalize active streaming run!
                if let stream = self.activeStream {
                    do {
                        if !self.streamPendingBuffer.isEmpty {
                            let tail = self.streamPendingBuffer
                            self.streamPendingBuffer.removeAll(keepingCapacity: false)
                            _ = try stream.feed(tail)
                        }
                        try stream.finalize()
                        let text = stream.text.display.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.activeStream = nil
                        let elapsed = Self.milliseconds(since: startClock)
                        cont.resume(returning: TranscriptionResult(
                            text: text,
                            detectedLanguage: language == ModelCatalog.autoLanguage ? nil : language,
                            durationMs: durationMs,
                            inferenceMs: elapsed,
                            usedStreaming: true
                        ))
                        return
                    } catch {
                        stream.reset()
                        self.activeStream = nil
                        self.streamPendingBuffer.removeAll(keepingCapacity: false)
                        // Fall through to full-clip offline decode
                    }
                }

                // 2) Batch path for non-streaming models (or stream fallback)
                guard let id = self.loadedModelID, let session = self.loadedSession else {
                    cont.resume(throwing: TranscriptionEngineError.modelNotLoaded)
                    return
                }
                let def = ModelCatalog.definition(for: id)
                let hint = def.runtimeLanguageHint(for: language)
                let options = RunOptions(
                    task: .transcribe,
                    timestamps: .none,
                    language: hint,
                    vocabulary: vocabulary
                )
                do {
                    let transcript = try session.run(fullAudio, options: options)
                    let text = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let elapsed = Self.milliseconds(since: startClock)
                    cont.resume(returning: TranscriptionResult(
                        text: text,
                        detectedLanguage: transcript.language,
                        durationMs: durationMs,
                        inferenceMs: elapsed,
                        usedStreaming: false
                    ))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let duration = ContinuousClock.now - start
        return Double(duration.components.seconds) * 1000.0 + Double(duration.components.attoseconds) / 1e15
    }
}
