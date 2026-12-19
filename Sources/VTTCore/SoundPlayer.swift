import AVFoundation
import AppKit
import Foundation

public enum SoundCue: String, Sendable {
    case start
    case stop
    case cancel
    case done
    case error
    case success
}

@MainActor
public final class SoundPlayer {
    private let soundsRootURL: URL?
    private var players: [String: AVAudioPlayer] = [:]
    private var auditionTask: Task<Void, Never>?

    public init(bundle: Bundle = .main) {
        if let url = bundle.url(forResource: "Sounds", withExtension: nil) {
            self.soundsRootURL = url
        } else if let resourceURL = bundle.resourceURL {
            let direct = resourceURL.appendingPathComponent("Sounds", isDirectory: true)
            let nested = resourceURL.appendingPathComponent("VTT_VTTApp.bundle/Sounds", isDirectory: true)
            let macBundleNested = resourceURL.appendingPathComponent("VTT_VTTApp.bundle/Contents/Resources/Sounds", isDirectory: true)
            if FileManager.default.fileExists(atPath: direct.path) {
                self.soundsRootURL = direct
            } else if FileManager.default.fileExists(atPath: nested.path) {
                self.soundsRootURL = nested
            } else if FileManager.default.fileExists(atPath: macBundleNested.path) {
                self.soundsRootURL = macBundleNested
            } else {
                self.soundsRootURL = nil
            }
        } else {
            self.soundsRootURL = nil
        }
    }

    public func preload(soundSet: SoundSet) {
        for cue in [SoundCue.start, .stop, .cancel, .done, .error, .success] {
            _ = player(for: soundSet, cue: cue)
        }
    }

    public func play(_ cue: SoundCue, soundSet: SoundSet, volume: Float, enabled: Bool) {
        guard enabled else { return }
        if let p = player(for: soundSet, cue: cue) {
            p.volume = max(0, min(1, volume))
            p.currentTime = 0
            p.play()
        } else if cue == .error {
            if let basso = NSSound(named: "Basso") {
                basso.volume = max(0, min(1, volume))
                basso.play()
            }
        }
    }

    /// Plays start -> stop -> done using Hex's audition timing (0ms, 1400ms, 2100ms).
    public func audition(soundSet: SoundSet, volume: Float) {
        auditionTask?.cancel()
        auditionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.play(.start, soundSet: soundSet, volume: volume, enabled: true)
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            self.play(.stop, soundSet: soundSet, volume: volume, enabled: true)
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self.play(.done, soundSet: soundSet, volume: volume, enabled: true)
        }
    }

    private func fileURL(for soundSet: SoundSet, cue: SoundCue) -> URL? {
        guard let root = soundsRootURL else { return nil }
        let relativePath: String?
        switch (soundSet, cue) {
        case (.riseAndFall, .start):
            relativePath = "soft/start.wav"
        case (.riseAndFall, .stop):
            relativePath = "rise_and_fall/stop.wav"
        case (.riseAndFall, .cancel):
            relativePath = "classic/cancel.wav"
        case (.riseAndFall, .done), (.riseAndFall, .error), (.riseAndFall, .success):
            relativePath = nil
        case (.classic, .done), (.classic, .error), (.classic, .success):
            relativePath = nil
        case (.thock, .done):
            relativePath = nil
        default:
            relativePath = "\(soundSet.rawValue)/\(cue.rawValue).wav"
        }
        guard let relativePath else { return nil }
        let url = root.appendingPathComponent(relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func player(for soundSet: SoundSet, cue: SoundCue) -> AVAudioPlayer? {
        let key = "\(soundSet.rawValue):\(cue.rawValue)"
        if let cached = players[key] {
            return cached
        }
        guard let url = fileURL(for: soundSet, cue: cue),
              let player = try? AVAudioPlayer(contentsOf: url)
        else {
            return nil
        }
        player.prepareToPlay()
        players[key] = player
        return player
    }
}
