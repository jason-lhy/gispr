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

    @Test func appliesSnippetsWithWordBoundariesAndPrecedence() {
        let snippets = [
            TextSnippet(trigger: "ai", replacement: "AI"),
            TextSnippet(trigger: "my email", replacement: "jason@example.com"),
            TextSnippet(trigger: "email", replacement: "SHOULD_NOT_MATCH_SHORT"),
            TextSnippet(trigger: "出发", replacement: "触发"),
            TextSnippet(trigger: "off", replacement: "ON", isEnabled: false)
        ]

        let result = TextPostProcessor.format(
            "Please send to my email about ai, off topic, 出发条件",
            snippets: snippets
        )
        #expect(result == "Please send to jason@example.com about AI, off topic, 触发条件")
    }

    @Test func insertsSpacingBetweenCJKAndLatinWithoutDoubling() {
        #expect(TextPostProcessor.format("使用Gispr2测试一下", autoSpaceCJKAndLatin: true) == "使用 Gispr2 测试一下")
        #expect(TextPostProcessor.format("使用 Gispr 测试", autoSpaceCJKAndLatin: true) == "使用 Gispr 测试")
    }

    @Test func stripsTrailingPeriodOnlyForShortSingleSentences() {
        #expect(TextPostProcessor.format("出发。", stripTrailingPeriodForShortText: true) == "出发")
        #expect(TextPostProcessor.format("Sounds good.", stripTrailingPeriodForShortText: true) == "Sounds good")
        #expect(TextPostProcessor.format("第一句。第二句。", stripTrailingPeriodForShortText: true) == "第一句。第二句。")
        #expect(TextPostProcessor.format("Wait...", stripTrailingPeriodForShortText: true) == "Wait...")
        #expect(TextPostProcessor.format("Check v1.0.", stripTrailingPeriodForShortText: true) == "Check v1.0.")
        let longText = "这是一段明显超过四十个字符用来测试不会自动去掉句末句号的长句子内容需要完整保留标点。"
        #expect(TextPostProcessor.format(longText, stripTrailingPeriodForShortText: true) == longText)
    }

    @Test func adaptsTrailingPunctuationToAppStyle() {
        #expect(TextPostProcessor.format("我马上到。", appStyle: .chat) == "我马上到")
        #expect(TextPostProcessor.format("git status。", appStyle: .code) == "git status")
        #expect(TextPostProcessor.format("我马上到。", appStyle: .document) == "我马上到。")
    }
}
