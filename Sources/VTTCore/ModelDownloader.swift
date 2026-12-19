import CryptoKit
import Foundation

public struct DownloadProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case downloading
        case verifying
        case completed
        case failed(String)
    }

    public let bytesWritten: Int64
    public let totalBytes: Int64
    public let phase: Phase

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(bytesWritten) / Double(totalBytes)))
    }
}

public enum ModelDownloadError: LocalizedError, Sendable {
    case httpError(Int)
    case checksumMismatch(expected: String, actual: String)
    case cancelled
    case missingFile

    public var errorDescription: String? {
        switch self {
        case .httpError(let code):
            return "Download failed (HTTP \(code))."
        case .checksumMismatch:
            return "Downloaded model failed integrity verification (SHA-256 mismatch)."
        case .cancelled:
            return "Download cancelled."
        case .missingFile:
            return "Model file not found on disk."
        }
    }
}

public actor ModelDownloader {
    public static let shared = ModelDownloader()

    private let modelsDirectory: URL
    private let fileManager = FileManager.default
    private var activeTasks: [String: Task<URL, Error>] = [:]

    public init(modelsDirectory: URL = AppSettings.modelsDirectory) {
        self.modelsDirectory = modelsDirectory
    }

    public func localURL(for artifact: GgufArtifact) -> URL {
        modelsDirectory.appendingPathComponent(artifact.localFilename)
    }

    public func isInstalled(_ artifact: GgufArtifact) -> Bool {
        let url = localURL(for: artifact)
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? UInt64
        else {
            return false
        }
        return size == artifact.bytes
    }

    public func installedModelIds() -> Set<TranscriptionModelId> {
        var result = Set<TranscriptionModelId>()
        for model in ModelCatalog.models where isInstalled(model.artifact) {
            result.insert(model.id)
        }
        return result
    }

    public func totalDiskUsageBytes() -> UInt64 {
        var total: UInt64 = 0
        for model in ModelCatalog.models where isInstalled(model.artifact) {
            total += model.artifact.bytes
        }
        if isInstalled(ModelCatalog.speechDetectorArtifact) {
            total += ModelCatalog.speechDetectorArtifact.bytes
        }
        return total
    }

    public func delete(_ artifact: GgufArtifact) throws {
        let url = localURL(for: artifact)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        let receipt = receiptURL(for: artifact)
        if fileManager.fileExists(atPath: receipt.path) {
            try? fileManager.removeItem(at: receipt)
        }
        let part = partialURL(for: artifact)
        if fileManager.fileExists(atPath: part.path) {
            try? fileManager.removeItem(at: part)
        }
    }

    public func cancel(_ artifact: GgufArtifact) {
        activeTasks[artifact.localFilename]?.cancel()
        activeTasks[artifact.localFilename] = nil
    }

    public func download(
        _ artifact: GgufArtifact,
        onProgress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        let key = artifact.localFilename
        if isInstalled(artifact) {
            let dest = localURL(for: artifact)
            onProgress(DownloadProgress(bytesWritten: Int64(artifact.bytes), totalBytes: Int64(artifact.bytes), phase: .completed))
            return dest
        }
        if let existing = activeTasks[key] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            try await self.performDownload(artifact, onProgress: onProgress)
        }
        activeTasks[key] = task
        defer { activeTasks[key] = nil }
        return try await task.value
    }

    private func receiptURL(for artifact: GgufArtifact) -> URL {
        modelsDirectory.appendingPathComponent(".\(artifact.localFilename).verified")
    }

    private func partialURL(for artifact: GgufArtifact) -> URL {
        modelsDirectory.appendingPathComponent(".\(artifact.localFilename).part")
    }

    private func performDownload(
        _ artifact: GgufArtifact,
        onProgress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let dest = localURL(for: artifact)
        let part = partialURL(for: artifact)
        let expectedTotal = Int64(artifact.bytes)

        var existingBytes: Int64 = 0
        if let attrs = try? fileManager.attributesOfItem(atPath: part.path),
           let size = attrs[.size] as? Int64 {
            existingBytes = size
            if existingBytes > expectedTotal {
                try? fileManager.removeItem(at: part)
                existingBytes = 0
            }
        }

        if existingBytes < expectedTotal {
            var request = URLRequest(url: artifact.downloadURL())
            request.timeoutInterval = 60
            if existingBytes > 0 {
                request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
            }

            let config = URLSessionConfiguration.default
            config.waitsForConnectivity = true
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ModelDownloadError.httpError(-1)
            }
            if http.statusCode != 200 && http.statusCode != 206 {
                throw ModelDownloadError.httpError(http.statusCode)
            }

            if http.statusCode == 200 && existingBytes > 0 {
                try? fileManager.removeItem(at: part)
                existingBytes = 0
            }

            if !fileManager.fileExists(atPath: part.path) {
                fileManager.createFile(atPath: part.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: part)
            defer { try? handle.close() }
            try handle.seekToEnd()

            var written = existingBytes
            var buffer = Data()
            buffer.reserveCapacity(256 * 1024)
            var lastReport = ContinuousClock.now

            onProgress(DownloadProgress(bytesWritten: written, totalBytes: expectedTotal, phase: .downloading))

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 256 * 1024 {
                    try handle.write(contentsOf: buffer)
                    written += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    let now = ContinuousClock.now
                    if now - lastReport >= .milliseconds(100) {
                        lastReport = now
                        onProgress(DownloadProgress(bytesWritten: written, totalBytes: expectedTotal, phase: .downloading))
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                written += Int64(buffer.count)
            }
            try handle.synchronize()
            onProgress(DownloadProgress(bytesWritten: written, totalBytes: expectedTotal, phase: .downloading))
        }

        // Verify SHA-256 checksum
        onProgress(DownloadProgress(bytesWritten: expectedTotal, totalBytes: expectedTotal, phase: .verifying))
        let digest = try sha256Hex(fileURL: part)
        guard digest == artifact.sha256 else {
            try? fileManager.removeItem(at: part)
            throw ModelDownloadError.checksumMismatch(expected: artifact.sha256, actual: digest)
        }

        // Atomic install
        if fileManager.fileExists(atPath: dest.path) {
            try fileManager.removeItem(at: dest)
        }
        try fileManager.moveItem(at: part, to: dest)
        let receipt = "\(artifact.bytes):\(artifact.sha256)\n"
        try? receipt.data(using: .utf8)?.write(to: receiptURL(for: artifact), options: .atomic)

        onProgress(DownloadProgress(bytesWritten: expectedTotal, totalBytes: expectedTotal, phase: .completed))
        return dest
    }

    private func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1024 * 1024
        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
