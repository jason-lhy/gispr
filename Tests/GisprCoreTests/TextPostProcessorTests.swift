import Testing
@testable import GisprCore

struct TextPostProcessorTests {
    @Test func cleansWhitespaceCodeFencesAndExcessBlankLines() {
        let input = "  ```\n第一行。\n\n\n\n第二行。\n```  "
        #expect(TextPostProcessor.clean(input) == "第一行。\n\n第二行。")
    }

    @Test func buildsPunctuatedWhisperConditioningPrompt() {
        let defaultPrompt = TextPostProcessor.whisperConditioningPrompt(vocabulary: [])
        #expect(defaultPrompt.contains("，"))
        #expect(defaultPrompt.contains("。"))

        let withVocab = TextPostProcessor.whisperConditioningPrompt(vocabulary: ["Gispr", "  ", "Gemini", "Gispr"])
        #expect(withVocab.contains("Gispr，Gemini"))
        #expect(withVocab.hasSuffix("。"))
    }
}
