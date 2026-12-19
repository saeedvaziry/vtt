import Foundation
import Testing
@testable import VTTCore

@Test func defaultModelMatchesHex() {
    #expect(TranscriptionModelId.defaultModel == .parakeetUnifiedEnglish)
    let def = ModelCatalog.definition(for: .defaultModel)
    #expect(def.name == "Parakeet Unified English")
    #expect(def.streams == true)
    #expect(def.supportsLanguage("en") == true)
    #expect(AppSettings().selectedModel == .parakeetUnifiedEnglish)
    #expect(AppSettings().hotkey == .option)
    #expect(AppSettings().soundSet == .classic)
}

@Test func catalogHasAllHexGgufModels() {
    #expect(ModelCatalog.models.count == 21)
    #expect(ModelCatalog.models.count == TranscriptionModelId.allCases.count)
    for model in ModelCatalog.models {
        #expect(model.artifact.sha256.count == 64)
        #expect(model.artifact.bytes > 100_000_000)
        #expect(model.artifact.downloadURL().scheme == "https")
        #expect(!model.languages.isEmpty)
    }
}

@Test func pickerRecommendationsMatchHexForEnglish() {
    let picker = ModelCatalog.pickerModels(for: "en")
    #expect(picker.count == ModelCatalog.models.count)
    #expect(picker[0].model.id == .parakeetUnifiedEnglish)
    #expect(picker[0].recommendation == .recommended)
    #expect(picker[1].model.id == .cohereTranscribe2)
    #expect(picker[1].recommendation == .mostAccurate)
    #expect(picker[2].model.id == .whisperLargeV3Turbo)
    #expect(picker[2].recommendation == .vocabulary)
}

@Test func kbAndNbWhisperDoNotCollideOnDisk() {
    let nb = ModelCatalog.definition(for: .nbWhisperMedium).artifact
    let kb = ModelCatalog.definition(for: .kbWhisperMedium).artifact
    #expect(nb.localFilename != kb.localFilename)
}

@Test func sileroVADArtifactIsValid() {
    let vad = ModelCatalog.speechDetectorArtifact
    #expect(vad.sha256.count == 64)
    #expect(vad.bytes == 1_241_056)
    #expect(vad.downloadURL().absoluteString.contains("silero-vad-v6.2"))
}
