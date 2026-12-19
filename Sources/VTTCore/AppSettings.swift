import Foundation

public enum DictationHotkey: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Hex's macOS default: hold either Option key.
    case option = "option"
    case rightOption = "right_option"
    case leftOption = "left_option"
    case fn = "fn"
    case rightCommand = "right_command"
    case rightControl = "right_control"
    case controlOption = "control_option"
    case optionCommand = "option_command"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .option: return "Option (⌥)"
        case .rightOption: return "Right Option (⌥)"
        case .leftOption: return "Left Option (⌥)"
        case .fn: return "Fn / Globe"
        case .rightCommand: return "Right Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        case .controlOption: return "Control + Option (⌃⌥)"
        case .optionCommand: return "Option + Command (⌥⌘)"
        }
    }

    public var shortSymbol: String {
        switch self {
        case .option: return "⌥"
        case .rightOption: return "R⌥"
        case .leftOption: return "L⌥"
        case .fn: return "Fn"
        case .rightCommand: return "R⌘"
        case .rightControl: return "R⌃"
        case .controlOption: return "⌃⌥"
        case .optionCommand: return "⌥⌘"
        }
    }
}

public enum SoundSet: String, Codable, CaseIterable, Sendable, Identifiable {
    case classic = "classic"
    case signature = "signature"
    case click = "click"
    case soft = "soft"
    case riseAndFall = "rise_and_fall"
    case wood = "wood"
    case analog = "analog"
    case thock = "thock"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .classic: return "Classic keys"
        case .signature: return "Kalimba"
        case .click: return "Click"
        case .soft: return "Soft tone"
        case .riseAndFall: return "Rise and fall"
        case .wood: return "Wood"
        case .analog: return "Warm synth"
        case .thock: return "Thock"
        }
    }

    public var character: String {
        switch self {
        case .classic: return "Two clicks to start, a swish to stop"
        case .signature: return "A kalimba motif that rises and comes home"
        case .click: return "Mechanical key clicks"
        case .soft: return "Warm, rounded blips"
        case .riseAndFall: return "A rising start and a lower, falling stop"
        case .wood: return "Soft marimba and hollow wood blocks"
        case .analog: return "A mellow analogue synth"
        case .thock: return "A deep, creamy keyboard key"
        }
    }

    public var hasDoneCue: Bool {
        switch self {
        case .classic, .thock, .riseAndFall:
            return false
        case .signature, .click, .soft, .wood, .analog:
            return true
        }
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var selectedModel: TranscriptionModelId = .defaultModel
    public var language: String = ModelCatalog.defaultLanguage
    public var hotkey: DictationHotkey = .option
    public var doubleTapLock: Bool = true
    public var soundSet: SoundSet = .classic
    public var soundsEnabled: Bool = true
    public var soundVolume: Float = 0.65
    public var selectedMicrophoneUID: String? = nil
    public var showHUDWhenIdle: Bool = false
    public var showLiveTranscriptInHUD: Bool = true
    public var restoreClipboardAfterPaste: Bool = true
    public var launchAtLogin: Bool = false
    public var useVAD: Bool = true
    public var customVocabulary: [String] = []
    public var keepModelWarmSeconds: Double = 300

    public init() {}

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("VTT", isDirectory: true)
    }

    public static var modelsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Models", isDirectory: true)
    }

    public static var settingsURL: URL {
        appSupportDirectory.appendingPathComponent("settings.json")
    }

    public static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return AppSettings()
        }
        return decoded
    }

    public func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.appSupportDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Self.settingsURL, options: .atomic)
        }
    }
}
