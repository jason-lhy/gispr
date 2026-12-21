import Testing
@testable import GisprCore

struct TextPostProcessorTests {
    @Test func cleansWhitespaceCodeFencesAndExcessBlankLines() {
        let input = "  ```\n第一行。\n\n\n\n第二行。\n```  "
        #expect(TextPostProcessor.clean(input) == "第一行。\n\n第二行。")
    }

    @Test func stripsNonSpeechArtifactsAndExactSilenceHallucinations() {
        #expect(TextPostProcessor.clean("[BLANK_AUDIO] Hello world [Silence]") == "Hello world")
        #expect(TextPostProcessor.clean("谢谢观看。") == "")
        #expect(TextPostProcessor.clean("Thank you for watching.") == "")
        #expect(TextPostProcessor.clean("谢谢观看大家") == "谢谢观看大家")
    }

    @Test func buildsLanguageAwareWhisperConditioningPrompt() {
        let zhDefault = TextPostProcessor.whisperConditioningPrompt(language: "zh", vocabulary: [])
        #expect(zhDefault?.contains("，") == true)
        #expect(zhDefault?.contains("。") == true)

        let zhVocab = TextPostProcessor.whisperConditioningPrompt(language: "zh", vocabulary: ["Gispr", "  ", "Gemini", "Gispr"])
        #expect(zhVocab?.contains("Gispr，Gemini") == true)
        #expect(zhVocab?.hasSuffix("。") == true)

        #expect(TextPostProcessor.whisperConditioningPrompt(language: "en", vocabulary: []) == nil)

        let enVocab = TextPostProcessor.whisperConditioningPrompt(language: "en", vocabulary: ["Gispr", "WhisperKit"])
        #expect(enVocab == "Keywords: Gispr, WhisperKit.")

        #expect(TextPostProcessor.whisperConditioningPrompt(language: nil, vocabulary: []) == nil)
        #expect(TextPostProcessor.whisperConditioningPrompt(language: nil, vocabulary: ["Gispr"]) == "Gispr")
    }
}
