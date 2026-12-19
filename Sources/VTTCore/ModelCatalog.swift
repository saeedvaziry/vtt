import Foundation

public enum TranscriptionModelId: String, Codable, CaseIterable, Sendable, Identifiable, Hashable {
    case parakeetUnifiedEnglish = "parakeet_unified_en"
    case parakeetV2 = "parakeet_v2"
    case parakeetV3 = "parakeet_v3"
    case orukeet = "orukeet"
    case fluidSpeechPro = "fluid_speech_pro"
    case whisperLargeV3Turbo = "whisper_large_v3_turbo"
    case qwen3Asr06B = "qwen3_asr06_b"
    case qwen3Asr17B = "qwen3_asr_1_7b"
    case qwenCleoAsr17B = "qwencleo_asr_1_7b"
    case ivritWhisperLargeV3Turbo = "ivrit_whisper_large_v3_turbo"
    case cohereTranscribe = "cohere_transcribe"
    case cohereTranscribe2 = "cohere_transcribe_2"
    case cohereTranscribe2Nano = "cohere_transcribe_2_nano"
    case underdogBark3Pro = "underdog_bark_3_pro"
    case underdogBark3Clean = "underdog_bark_3_clean"
    case parakeetUltra = "parakeet_ultra"
    case nemotron35Asr = "nemotron_3_5_asr"
    case gigaAmV3 = "gigaam_v3"
    case nbWhisperMedium = "nb_whisper_medium"
    case kbWhisperMedium = "kb_whisper_medium"
    case graniteSpeech5 = "granite_speech_5"

    public var id: String { rawValue }

    /// Hex's exact out-of-the-box default model.
    public static let defaultModel: TranscriptionModelId = .parakeetUnifiedEnglish
}

public enum ModelRecommendation: String, Sendable, Codable, Equatable {
    case recommended
    case fastest
    case mostAccurate
    case vocabulary

    public var label: String {
        switch self {
        case .recommended: return "Recommended"
        case .fastest: return "Fastest"
        case .mostAccurate: return "Most accurate"
        case .vocabulary: return "Vocabulary"
        }
    }
}

public struct GgufArtifact: Sendable, Equatable, Hashable {
    public let filename: String
    public let storedAs: String?
    public let revision: String
    public let repository: String
    public let bytes: UInt64
    public let sha256: String
    public let architecture: String
    public let variant: String

    public var localFilename: String { storedAs ?? filename }

    public func downloadURL(endpoint: String = "https://huggingface.co") -> URL {
        let base = endpoint.hasSuffix("/") ? String(endpoint.dropLast()) : endpoint
        return URL(string: "\(base)/\(repository)/resolve/\(revision)/\(filename)")!
    }
}

public struct ModelDefinition: Sendable, Identifiable, Equatable, Hashable {
    public let id: TranscriptionModelId
    public let name: String
    public let realtime: String
    public let wordErrorRate: Double?
    public let streams: Bool
    public let artifact: GgufArtifact
    public let languages: [String]
    public let acceptsLanguageHint: Bool
    public let supportsLanguageDetection: Bool

    public var sizeLabel: String {
        if artifact.bytes >= 1_000_000_000 {
            return String(format: "%.1f GB", Double(artifact.bytes) / 1_000_000_000.0)
        }
        return "\(artifact.bytes / 1_000_000) MB"
    }

    public func supportsLanguage(_ language: String) -> Bool {
        if language == ModelCatalog.autoLanguage {
            return supportsLanguageDetection
        }
        return languages.contains("*") || languages.contains(language)
    }

    public func runtimeLanguage(for language: String) -> String {
        switch id {
        case .whisperLargeV3Turbo where language == "fil":
            return "tl"
        case .whisperLargeV3Turbo where language == "nb":
            return "no"
        case .nemotron35Asr:
            return ModelCatalog.nemotron35Locales[language] ?? language
        default:
            return language
        }
    }

    public func runtimeLanguageHint(for language: String) -> String? {
        guard language != ModelCatalog.autoLanguage, acceptsLanguageHint else {
            return nil
        }
        // Omit forced Chinese hint on Qwen3-ASR to preserve English code-switching.
        if language == "zh" && artifact.architecture == "qwen3_asr" {
            return nil
        }
        return runtimeLanguage(for: language)
    }

    public var defaultLanguage: String {
        supportsLanguage("en") ? "en" : (languages.first ?? "en")
    }

    public func resolvedLanguage(for language: String) -> String {
        supportsLanguage(language) ? language : defaultLanguage
    }

    public var languageChoices: [String] {
        var result = ModelCatalog.languages
            .map(\.code)
            .filter { supportsLanguage($0) }
        for code in languages where code != "*" && !ModelCatalog.isListedLanguage(code) {
            if !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }
}

public struct LanguageChoice: Sendable, Identifiable, Equatable, Hashable {
    public let code: String
    public let name: String
    public var id: String { code }
}

public struct PickerModelEntry: Sendable, Identifiable, Equatable {
    public let model: ModelDefinition
    public let recommendation: ModelRecommendation?
    public let supportsSelectedLanguage: Bool
    public var id: TranscriptionModelId { model.id }
}

public enum ModelCatalog {
    public static let autoLanguage = "auto"
    public static let defaultLanguage = "en"

    /// Silero VAD v6.2 — skips silence so models don't hallucinate on room noise.
    public static let speechDetectorArtifact = GgufArtifact(
        filename: "silero-vad-v6.2-F32.gguf",
        storedAs: nil,
        revision: "a9b2d61c20ae4ddf3644edb34969e8185a485448",
        repository: "handy-computer/silero-vad-v6.2-gguf",
        bytes: 1_241_056,
        sha256: "0d871a800c420fdd5d1b17a3aea4296d1c39608f0ff4a9295eb76457eb1c88e6",
        architecture: "silero_vad",
        variant: "v6.2"
    )

    public static let parakeetV3Languages: [String] = [
        "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt",
        "pl", "pt", "ro", "ru", "sk", "sl", "es", "sv", "uk",
    ]

    public static let qwenLanguages: [String] = [
        "zh", "en", "yue", "ar", "de", "fr", "es", "pt", "id", "it", "ko", "ru", "th", "vi", "ja",
        "tr", "hi", "ms", "nl", "sv", "da", "fi", "pl", "cs", "fil", "fa", "el", "ro", "hu", "mk",
    ]

    public static let cohereLanguages: [String] = [
        "en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko",
    ]

    public static let graniteSpeech5Languages: [String] = [
        "en", "fr", "de", "es", "pt", "it", "ja",
    ]

    public static let nemotron35Languages: [String] = [
        "en", "es", "fr", "de", "it", "pt", "nl", "tr", "ru", "uk", "pl", "cs", "sk", "bg", "hr", "ro",
        "hu", "sv", "da", "fi", "et", "ar", "hi", "ja", "ko", "zh", "vi",
    ]

    public static let nemotron35Locales: [String: String] = [
        "en": "en-US", "es": "es-ES", "fr": "fr-FR", "de": "de-DE", "it": "it-IT", "pt": "pt-BR",
        "nl": "nl-NL", "tr": "tr-TR", "ru": "ru-RU", "uk": "uk-UA", "pl": "pl-PL", "cs": "cs-CZ",
        "sk": "sk-SK", "bg": "bg-BG", "hr": "hr-HR", "ro": "ro-RO", "hu": "hu-HU", "sv": "sv-SE",
        "da": "da-DK", "fi": "fi-FI", "et": "et-EE", "ar": "ar-AR", "hi": "hi-IN", "ja": "ja-JP",
        "ko": "ko-KR", "zh": "zh-CN", "vi": "vi-VN",
    ]

    public static let languages: [LanguageChoice] = [
        LanguageChoice(code: autoLanguage, name: "Auto"),
        LanguageChoice(code: "en", name: "English"),
        LanguageChoice(code: "zh", name: "Mandarin Chinese"),
        LanguageChoice(code: "yue", name: "Cantonese"),
        LanguageChoice(code: "ja", name: "Japanese"),
        LanguageChoice(code: "ko", name: "Korean"),
        LanguageChoice(code: "es", name: "Spanish"),
        LanguageChoice(code: "fr", name: "French"),
        LanguageChoice(code: "de", name: "German"),
        LanguageChoice(code: "pt", name: "Portuguese"),
        LanguageChoice(code: "it", name: "Italian"),
        LanguageChoice(code: "ar", name: "Arabic"),
        LanguageChoice(code: "hi", name: "Hindi"),
        LanguageChoice(code: "bn", name: "Bangla"),
        LanguageChoice(code: "vi", name: "Vietnamese"),
        LanguageChoice(code: "ru", name: "Russian"),
        LanguageChoice(code: "uk", name: "Ukrainian"),
        LanguageChoice(code: "nl", name: "Dutch"),
        LanguageChoice(code: "pl", name: "Polish"),
        LanguageChoice(code: "tr", name: "Turkish"),
        LanguageChoice(code: "sv", name: "Swedish"),
        LanguageChoice(code: "da", name: "Danish"),
        LanguageChoice(code: "no", name: "Norwegian"),
        LanguageChoice(code: "fi", name: "Finnish"),
        LanguageChoice(code: "cs", name: "Czech"),
        LanguageChoice(code: "el", name: "Greek"),
        LanguageChoice(code: "ro", name: "Romanian"),
        LanguageChoice(code: "hu", name: "Hungarian"),
        LanguageChoice(code: "id", name: "Indonesian"),
        LanguageChoice(code: "ms", name: "Malay"),
        LanguageChoice(code: "th", name: "Thai"),
        LanguageChoice(code: "fa", name: "Persian"),
        LanguageChoice(code: "he", name: "Hebrew"),
        LanguageChoice(code: "bg", name: "Bulgarian"),
        LanguageChoice(code: "hr", name: "Croatian"),
        LanguageChoice(code: "et", name: "Estonian"),
        LanguageChoice(code: "lv", name: "Latvian"),
        LanguageChoice(code: "lt", name: "Lithuanian"),
        LanguageChoice(code: "mt", name: "Maltese"),
        LanguageChoice(code: "sk", name: "Slovak"),
        LanguageChoice(code: "sl", name: "Slovenian"),
        LanguageChoice(code: "mk", name: "Macedonian"),
        LanguageChoice(code: "fil", name: "Filipino"),
        LanguageChoice(code: "km", name: "Khmer"),
        LanguageChoice(code: "az", name: "Azerbaijani"),
        LanguageChoice(code: "ca", name: "Catalan"),
    ]

    private static let listedLanguageCodes: Set<String> = Set(languages.map(\.code))
    private static let languageNames: [String: String] = Dictionary(uniqueKeysWithValues: languages.map { ($0.code, $0.name) })

    public static func isListedLanguage(_ code: String) -> Bool {
        listedLanguageCodes.contains(code)
    }

    public static func languageName(_ code: String) -> String {
        languageNames[code] ?? code
    }

    public static func menuOrder(_ codes: [String]) -> [String] {
        codes.sorted { lhs, rhs in
            let lAuto = lhs == autoLanguage
            let rAuto = rhs == autoLanguage
            if lAuto != rAuto { return lAuto }
            return languageName(lhs).localizedCaseInsensitiveCompare(languageName(rhs)) == .orderedAscending
        }
    }

    /// Exact Hex GGUF model catalog (21 models). Default is `parakeetUnifiedEnglish`.
    public static let models: [ModelDefinition] = [
        ModelDefinition(
            id: .parakeetUnifiedEnglish,
            name: "Parakeet Unified English",
            realtime: "~163x",
            wordErrorRate: 1.60,
            streams: true,
            artifact: GgufArtifact(
                filename: "parakeet-unified-en-0.6b-Q8_0.gguf",
                storedAs: nil,
                revision: "7e948f21b7bdbac698d3318db9d350f1096f3b6c",
                repository: "handy-computer/parakeet-unified-en-0.6b-gguf",
                bytes: 731_357_568,
                sha256: "4b50b6dd862bf6e346929aaf4f5eaacec003bfa3f56462d6c874b41ef2f38795",
                architecture: "parakeet",
                variant: "unified-en-0.6b"
            ),
            languages: ["en"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .parakeetV2,
            name: "Parakeet v2",
            realtime: "~55x",
            wordErrorRate: 1.69,
            streams: false,
            artifact: GgufArtifact(
                filename: "parakeet-tdt-0.6b-v2-Q8_0.gguf",
                storedAs: nil,
                revision: "07cee0616125a08ef619729bb47f40ef747e4bc4",
                repository: "handy-computer/parakeet-tdt-0.6b-v2-gguf",
                bytes: 729_574_912,
                sha256: "f0d0e99cebb6d3b83f1f7069b82b5d3c2e39a54545b0da039cb4bafd9c4e5caa",
                architecture: "parakeet",
                variant: "tdt-0.6b-v2"
            ),
            languages: ["en"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .parakeetV3,
            name: "Parakeet v3",
            realtime: "~33x",
            wordErrorRate: 1.94,
            streams: false,
            artifact: GgufArtifact(
                filename: "parakeet-tdt-0.6b-v3-Q8_0.gguf",
                storedAs: nil,
                revision: "85ac09ea12fc4b1112fa76810059364bc6adc9de",
                repository: "handy-computer/parakeet-tdt-0.6b-v3-gguf",
                bytes: 739_508_576,
                sha256: "5859f77944efcd8eafa23a6350731960b2b55b2203df51f319665c807d802cc7",
                architecture: "parakeet",
                variant: "tdt-0.6b-v3"
            ),
            languages: parakeetV3Languages,
            acceptsLanguageHint: false,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .orukeet,
            name: "Orukeet",
            realtime: "~33x",
            wordErrorRate: 1.86,
            streams: false,
            artifact: GgufArtifact(
                filename: "orukeet-Q8_0.gguf",
                storedAs: nil,
                revision: "c5511a3850fce1cbbfa5d94ef815966e1d99275f",
                repository: "handy-computer/orukeet-gguf",
                bytes: 739_508_704,
                sha256: "68cd64b2a6c3c747f0a9f109884ed75b277c266c0fb8e5888c5a9f4d824fb9f7",
                architecture: "parakeet",
                variant: "tdt-0.6b-orukeet"
            ),
            languages: parakeetV3Languages,
            acceptsLanguageHint: false,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .fluidSpeechPro,
            name: "Fluid Speech Pro",
            realtime: "~33x",
            wordErrorRate: nil,
            streams: false,
            artifact: GgufArtifact(
                filename: "fluid-speech-pro-Q8_0.gguf",
                storedAs: nil,
                revision: "d59dc79f7e04715c5b0ba07f01106f71ebea97dc",
                repository: "TalkMate/fluid-speech-pro-gguf",
                bytes: 741_819_456,
                sha256: "c3848e98e1c54add4ff425e183b1f8cdb2a54ba6d576d08b07a07855634d693c",
                architecture: "parakeet",
                variant: "tdt-0.6b-fluid-speech-pro"
            ),
            languages: parakeetV3Languages,
            acceptsLanguageHint: false,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .whisperLargeV3Turbo,
            name: "Whisper large-v3-turbo",
            realtime: "~19x",
            wordErrorRate: 2.01,
            streams: false,
            artifact: GgufArtifact(
                filename: "whisper-large-v3-turbo-Q8_0.gguf",
                storedAs: nil,
                revision: "d222c9f621c1128299248f2ded4d8a1820519780",
                repository: "handy-computer/whisper-large-v3-turbo-gguf",
                bytes: 886_381_824,
                sha256: "d5e65f2b0828802ae2c231673d31982cebe3a778c95d9494a9f3efee6bd17448",
                architecture: "whisper",
                variant: "whisper-large-v3-turbo"
            ),
            languages: ["*"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .qwen3Asr06B,
            name: "Qwen3-ASR 0.6B",
            realtime: "~16x",
            wordErrorRate: 7.64,
            streams: false,
            artifact: GgufArtifact(
                filename: "Qwen3-ASR-0.6B-Q8_0.gguf",
                storedAs: nil,
                revision: "e4e16599b900eb0cb36e524514756bb92eb092b7",
                repository: "handy-computer/Qwen3-ASR-0.6B-gguf",
                bytes: 850_423_456,
                sha256: "f081b2d5e23bd669d92cc331d722a8a0681943b8e6f34b48996fd5c319b5acd8",
                architecture: "qwen3_asr",
                variant: "qwen3-asr-0.6b"
            ),
            languages: qwenLanguages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .qwen3Asr17B,
            name: "Qwen3-ASR 1.7B",
            realtime: "~9x",
            wordErrorRate: 7.14,
            streams: false,
            artifact: GgufArtifact(
                filename: "Qwen3-ASR-1.7B-Q8_0.gguf",
                storedAs: nil,
                revision: "0e0a596e3959c3f3f2ab7d443a5b6f0f4a4bba6f",
                repository: "handy-computer/Qwen3-ASR-1.7B-gguf",
                bytes: 2_185_030_624,
                sha256: "9a0d81792dfea2d5f278b8a63deb3ea6e02139ce42c2301f32ea19c4f77526b7",
                architecture: "qwen3_asr",
                variant: "qwen3-asr-1.7b"
            ),
            languages: qwenLanguages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .qwenCleoAsr17B,
            name: "QwenCleo-ASR 1.7B",
            realtime: "~9x",
            wordErrorRate: 19.85,
            streams: false,
            artifact: GgufArtifact(
                filename: "QwenCleo-ASR-1.7B-Q8_0.gguf",
                storedAs: nil,
                revision: "08c66976a0496e1e3f1a88965eea123631e634fa",
                repository: "reomar15/QwenCleo-ASR-transcribe-cpp-GGUF",
                bytes: 2_185_030_816,
                sha256: "43bae9d5d7a26684b4a0faf1abc6e872b5825cc9147dbb7200da9ff4c5d12f87",
                architecture: "qwen3_asr",
                variant: "qwen3-asr-1.7b"
            ),
            languages: ["ar"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .ivritWhisperLargeV3Turbo,
            name: "ivrit.ai Whisper large-v3-turbo",
            realtime: "~19x",
            wordErrorRate: 18.45,
            streams: false,
            artifact: GgufArtifact(
                filename: "ivrit-whisper-large-v3-turbo-Q8_0.gguf",
                storedAs: nil,
                revision: "a12befaff80add995ac6a8fe10cbb7f38438c7b5",
                repository: "adolan/ivrit-whisper-large-v3-turbo-gguf",
                bytes: 886_381_536,
                sha256: "23756afa3d3c52cd3cb55e259c8373373eba6d19c3858a67531ba2772b7f272f",
                architecture: "whisper",
                variant: "ivrit-whisper-large-v3-turbo"
            ),
            languages: ["he"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .cohereTranscribe,
            name: "Cohere Transcribe",
            realtime: "73x",
            wordErrorRate: 1.27,
            streams: false,
            artifact: GgufArtifact(
                filename: "cohere-transcribe-03-2026-Q8_0.gguf",
                storedAs: nil,
                revision: "dfa4adebb64f3076b7b6b90b721275cc069cb421",
                repository: "handy-computer/cohere-transcribe-03-2026-gguf",
                bytes: 2_410_655_232,
                sha256: "931916663432fd895423a4291a8400221802b288967ca2d435fc5e3141c9e71e",
                architecture: "cohere_asr",
                variant: "cohere-transcribe-03-2026"
            ),
            languages: cohereLanguages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .cohereTranscribe2,
            name: "Cohere Transcribe 2",
            realtime: "~93x",
            wordErrorRate: 1.37,
            streams: false,
            artifact: GgufArtifact(
                filename: "cohere-transcribe-2.0-Q8_0.gguf",
                storedAs: nil,
                revision: "c5ee570b152bafdede71a08da15a10526d889209",
                repository: "handy-computer/cohere-transcribe-2.0-gguf",
                bytes: 2_352_361_856,
                sha256: "5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca",
                architecture: "cohere_v2",
                variant: "cohere-transcribe-2.0"
            ),
            languages: cohereLanguages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .cohereTranscribe2Nano,
            name: "Cohere Transcribe 2 Nano",
            realtime: "~110x",
            wordErrorRate: 1.59,
            streams: false,
            artifact: GgufArtifact(
                filename: "cohere-transcribe-2.0-nano-Q8_0.gguf",
                storedAs: nil,
                revision: "e964315c3683c5c767418452ccce0819f455ac11",
                repository: "handy-computer/cohere-transcribe-2.0-nano-gguf",
                bytes: 527_797_280,
                sha256: "2afb16bce03e75f2c25aefc3dbc0eaba8734a98a6ddb3bba50147d6b6fcbcd89",
                architecture: "cohere_v2",
                variant: "cohere-transcribe-2.0-nano"
            ),
            languages: cohereLanguages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .underdogBark3Pro,
            name: "Underdog Bark 3.0 Pro",
            realtime: "~33x",
            wordErrorRate: 1.38,
            streams: false,
            artifact: GgufArtifact(
                filename: "underdog-bark-3.0-pro-Q8_0.gguf",
                storedAs: nil,
                revision: "5c10586263806666c0a8b4905a3346a7c679803e",
                repository: "joshthomasdev/underdog-bark-3.0-pro-gguf",
                bytes: 739_508_480,
                sha256: "472d151cc1546bd30629c4c25df3a8e555e8990845843ddafe76800c640e9865",
                architecture: "parakeet",
                variant: "tdt-0.6b-bark-3.0-pro"
            ),
            languages: ["en"],
            acceptsLanguageHint: false,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .underdogBark3Clean,
            name: "Underdog Bark 3.0 Clean",
            realtime: "~33x",
            wordErrorRate: 1.71,
            streams: false,
            artifact: GgufArtifact(
                filename: "underdog-bark-3.0-clean-Q8_0.gguf",
                storedAs: nil,
                revision: "868701fd53d62c59d759ed1d79e095118f3fa7b9",
                repository: "joshthomasdev/underdog-bark-3.0-clean-gguf",
                bytes: 739_508_480,
                sha256: "42ec2f70a3d14842e322391baf5186b2829f271cc7e396aed25580135ae46fae",
                architecture: "parakeet",
                variant: "tdt-0.6b-bark-3.0-clean"
            ),
            languages: ["en"],
            acceptsLanguageHint: false,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .parakeetUltra,
            name: "Parakeet Ultra",
            realtime: "~33x",
            wordErrorRate: 1.80,
            streams: false,
            artifact: GgufArtifact(
                filename: "parakeet-ultra-Q8_0.gguf",
                storedAs: nil,
                revision: "a1539be1b849ea7463b88343e5277b373d0c4ea9",
                repository: "handy-computer/parakeet-ultra-gguf",
                bytes: 740_363_168,
                sha256: "007a59761e9258779f189df396b50d12b83bb5b79e66df4b955c230d2f2a0a59",
                architecture: "parakeet",
                variant: "tdt-0.6b-ultra"
            ),
            languages: parakeetV3Languages,
            acceptsLanguageHint: false,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .nemotron35Asr,
            name: "Nemotron 3.5 ASR",
            realtime: "~25x",
            wordErrorRate: 3.05,
            streams: true,
            artifact: GgufArtifact(
                filename: "nemotron-3.5-asr-streaming-0.6b-Q8_0.gguf",
                storedAs: nil,
                revision: "53ce288f69326b415aeef030cfcb02a08a8096dd",
                repository: "handy-computer/nemotron-3.5-asr-streaming-0.6b-gguf",
                bytes: 751_094_240,
                sha256: "b94545b313b3223fda7b2857a52681da813935c2127643d1e9ff0c23d988089c",
                architecture: "parakeet",
                variant: "nemotron-3.5-asr-streaming-0.6b"
            ),
            languages: nemotron35Languages,
            acceptsLanguageHint: true,
            supportsLanguageDetection: true
        ),
        ModelDefinition(
            id: .gigaAmV3,
            name: "GigaAM v3",
            realtime: "~40x",
            wordErrorRate: 5.37,
            streams: false,
            artifact: GgufArtifact(
                filename: "gigaam-v3-e2e-rnnt-Q8_0.gguf",
                storedAs: nil,
                revision: "3efd5b39882ceadca5570a8fb9fa1a2c801d6d6d",
                repository: "handy-computer/gigaam-v3-e2e-rnnt-gguf",
                bytes: 273_724_832,
                sha256: "78d63b47723b7f8d78c6113a6ef983b5a86e2a86f6c273e1f5cb6967b1c4467a",
                architecture: "gigaam",
                variant: "gigaam-v3-e2e-rnnt"
            ),
            languages: ["ru"],
            acceptsLanguageHint: false,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .nbWhisperMedium,
            name: "NB-Whisper Medium",
            realtime: "~17x",
            wordErrorRate: 6.68,
            streams: false,
            artifact: GgufArtifact(
                filename: "ggml-model-q5_0.bin",
                storedAs: nil,
                revision: "0ed074d5985bd56ca4140159a9dbffbc3fb5117e",
                repository: "NbAiLab/nb-whisper-medium",
                bytes: 539_212_484,
                sha256: "18733de634af639a43b0f8c5f5a2ea0920de4c5b32a5570ec130981581c0e5e7",
                architecture: "whisper",
                variant: "whisper-medium"
            ),
            languages: ["no"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .kbWhisperMedium,
            name: "KB-Whisper Medium",
            realtime: "~17x",
            wordErrorRate: 6.6,
            streams: false,
            artifact: GgufArtifact(
                filename: "ggml-model-q5_0.bin",
                storedAs: "kb-whisper-medium-q5_0.bin",
                revision: "0abe10b9d7f75d0902656e5c06c5c4d549604dc5",
                repository: "KBLab/kb-whisper-medium",
                bytes: 539_212_484,
                sha256: "7f8762e0ade9e0073674c0d5acae942a0b1ea98add9baa008ee89c94eaba43d0",
                architecture: "whisper",
                variant: "whisper-medium"
            ),
            languages: ["sv"],
            acceptsLanguageHint: true,
            supportsLanguageDetection: false
        ),
        ModelDefinition(
            id: .graniteSpeech5,
            name: "Granite Speech 5.0",
            realtime: "~25x",
            wordErrorRate: 4.77,
            streams: false,
            artifact: GgufArtifact(
                filename: "granite-speech-5.0-470m-turboctc-multilingual-Q8_0.gguf",
                storedAs: nil,
                revision: "62f64d9d5ad35989b06caf199cafe7155944a22b",
                repository: "17slever17/granite-speech-5.0-470m-turboctc-multilingual-GGUF",
                bytes: 505_663_136,
                sha256: "f3efdc05b85b3a764bb5bb7022e69f61cafcecc11605c881c6396a6ed07ec91b",
                architecture: "granite_speech5_ctc",
                variant: "granite-speech-5.0-470m-turboctc"
            ),
            languages: graniteSpeech5Languages,
            acceptsLanguageHint: false,
            supportsLanguageDetection: true
        ),
    ]

    private static let modelsById: [TranscriptionModelId: ModelDefinition] =
        Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })

    public static func definition(for id: TranscriptionModelId) -> ModelDefinition {
        modelsById[id]!
    }

    public static func recommendations(for language: String) -> [(TranscriptionModelId, ModelRecommendation)] {
        switch language {
        case autoLanguage:
            return [(.whisperLargeV3Turbo, .recommended), (.qwen3Asr06B, .fastest)]
        case "en":
            return [
                (.parakeetUnifiedEnglish, .recommended),
                (.cohereTranscribe2, .mostAccurate),
                (.whisperLargeV3Turbo, .vocabulary),
            ]
        case "zh":
            return [(.qwen3Asr06B, .recommended), (.qwen3Asr17B, .mostAccurate)]
        case "yue", "ko":
            return [(.qwen3Asr06B, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
        case "ja":
            return [(.whisperLargeV3Turbo, .recommended)]
        case "el":
            return [(.cohereTranscribe2, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
        case "fi", "da":
            return [(.whisperLargeV3Turbo, .recommended), (.parakeetV3, .fastest)]
        case "mt":
            return [(.parakeetV3, .recommended)]
        case "ar":
            return [(.whisperLargeV3Turbo, .recommended), (.cohereTranscribe2, .mostAccurate)]
        case "tr", "ms", "fil", "fa", "mk":
            return [(.whisperLargeV3Turbo, .recommended)]
        case "he":
            return [(.ivritWhisperLargeV3Turbo, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
        case "ru":
            return [(.gigaAmV3, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
        case "no":
            return [(.nbWhisperMedium, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
        case "sv":
            return [(.kbWhisperMedium, .recommended), (.parakeetV3, .fastest), (.whisperLargeV3Turbo, .vocabulary)]
        case "vi":
            return [
                (.qwen3Asr06B, .recommended),
                (.cohereTranscribe2, .mostAccurate),
                (.whisperLargeV3Turbo, .vocabulary),
            ]
        default:
            if parakeetV3Languages.contains(language) {
                return [(.parakeetV3, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
            }
            if qwenLanguages.contains(language) {
                return [(.qwen3Asr06B, .recommended), (.whisperLargeV3Turbo, .vocabulary)]
            }
            return [(.whisperLargeV3Turbo, .recommended)]
        }
    }

    /// Picker order matching Hex: recommendations first, then models supporting `language`, then the rest.
    public static func pickerModels(for language: String) -> [PickerModelEntry] {
        let recs = recommendations(for: language)
        let recIDs = Set(recs.map(\.0))
        var entries: [PickerModelEntry] = recs.map { id, rec in
            PickerModelEntry(model: definition(for: id), recommendation: rec, supportsSelectedLanguage: true)
        }
        let others = models.filter { !recIDs.contains($0.id) }
        for model in others where model.supportsLanguage(language) {
            entries.append(PickerModelEntry(model: model, recommendation: nil, supportsSelectedLanguage: true))
        }
        for model in others where !model.supportsLanguage(language) {
            entries.append(PickerModelEntry(model: model, recommendation: nil, supportsSelectedLanguage: false))
        }
        return entries
    }
}
