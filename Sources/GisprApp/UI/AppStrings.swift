import Foundation
import GisprCore

struct AppStrings: Sendable {
    let language: AppLanguage

    var isChinese: Bool {
        language == .simplifiedChinese
    }

    func t(_ english: String, _ chinese: String) -> String {
        isChinese ? chinese : english
    }

    var askQuickPrompts: [String] {
        if isChinese {
            return [
                "列出所有 Action Items",
                "有哪些未决风险或待确认问题？",
                "写一段发 Slack 的总结",
            ]
        }
        return [
            "List all action items",
            "What risks or open questions remain?",
            "Draft a short Slack summary",
        ]
    }

    func destinationTitle(_ destination: WorkspaceDestination) -> String {
        switch destination {
        case .dictation: t("Dictation", "听写")
        case .meetings: t("Meetings", "会议")
        case .vocabulary: t("Vocabulary", "词库")
        case .snippets: t("Snippets", "替换规则")
        case .settings: t("Settings", "设置")
        }
    }

    func engineShortLabel(_ mode: TranscriptionEngineMode) -> String {
        switch mode {
        case .geminiOnly: "Gemini"
        case .geminiWithLocalFallback: t("Auto", "自动")
        case .localOnly: t("Local", "本地")
        }
    }

    func engineDisplayName(_ mode: TranscriptionEngineMode) -> String {
        switch mode {
        case .geminiOnly: t("Gemini only", "仅 Gemini")
        case .geminiWithLocalFallback: t("Gemini + Local Fallback", "Gemini + 本地回退")
        case .localOnly: t("Local only (WhisperKit)", "仅本地 (WhisperKit)")
        }
    }

    func engineSubtitle(_ mode: TranscriptionEngineMode) -> String {
        switch mode {
        case .geminiOnly:
            t("Always use Gemini API.", "始终使用 Gemini API。")
        case .geminiWithLocalFallback:
            t("Use Gemini first, fall back to a downloaded WhisperKit model on error or offline.", "优先使用 Gemini，出错或离线时回退到已下载的 WhisperKit 模型。")
        case .localOnly:
            t("Transcribe offline on Apple Silicon with zero API calls.", "在 Apple Silicon 上完全离线转写，不调用 API。")
        }
    }

    func meetingStatusLabel(_ status: MeetingRecordStatus) -> String {
        switch status {
        case .recording: t("Recording", "录音中")
        case .processing: t("Processing", "处理中")
        case .completed: t("Completed", "已完成")
        case .failed: t("Failed", "失败")
        }
    }

    func meetingTemplateName(_ template: MeetingSummaryTemplate) -> String {
        switch template {
        case .general: t("General", "通用")
        case .oneOnOne: t("1-on-1", "1-on-1")
        case .interview: t("Interview", "面试")
        case .retro: t("Retro", "复盘")
        }
    }

    func localModelDisplayName(_ preset: LocalWhisperModelPreset) -> String {
        switch preset {
        case .largeV3TurboCompact: t("Large v3 Turbo (632 MB, Recommended)", "Large v3 Turbo (632 MB，推荐)")
        case .largeV3Turbo: "Large v3 Turbo (954 MB)"
        case .small: t("Small (216 MB, Fast)", "Small (216 MB，快速)")
        case .base: t("Base (~145 MB, Lightest)", "Base (~145 MB，最轻量)")
        }
    }

    func localModelSubtitle(_ preset: LocalWhisperModelPreset) -> String {
        switch preset {
        case .largeV3TurboCompact:
            t("Best balance of mixed Chinese-English accuracy and memory.", "中英混合准确率与内存占用平衡最佳。")
        case .largeV3Turbo:
            t("Full Turbo Core ML weights with slightly higher quality.", "完整 Turbo Core ML 权重，质量略高。")
        case .small:
            t("Fast download and low RAM for quick fallback.", "下载快、内存低，适合快速回退。")
        case .base:
            t("Smallest footprint for emergency offline fallback.", "体积最小，适合应急离线回退。")
        }
    }

    func geminiModelDisplayName(_ preset: GeminiModelPreset) -> String {
        switch preset {
        case .transcribeSmart: t("gemini-transcribe-1 (Smart)", "gemini-transcribe-1 (智能)")
        case .flash38: "gemini-3.8-flash"
        case .flashLite: "gemini-3.5-flash-lite"
        case .flash: "gemini-3.5-flash"
        case .flash25: "gemini-2.5-flash"
        case .custom: t("Custom model", "自定义模型")
        }
    }

    func geminiModelSubtitle(_ preset: GeminiModelPreset) -> String {
        switch preset {
        case .transcribeSmart:
            t("Dedicated STT with smart filler cleanup and custom vocabulary", "专用语音转写模型，支持去口头禅和自定义词库")
        case .flash38:
            t("Frontier Flash multimodal transcription", "新一代 Flash 多模态转写")
        case .flashLite:
            t("Fast low-cost multimodal transcription", "快速低成本多模态转写")
        case .flash:
            t("Balanced multimodal transcription", "均衡多模态转写")
        case .flash25:
            t("Fallback multimodal Flash model", "备选 Flash 多模态模型")
        case .custom:
            t("Enter any Gemini model ID", "输入任意 Gemini 模型 ID")
        }
    }

    func summaryModelDisplayName(_ preset: MeetingSummaryModelPreset) -> String {
        switch preset {
        case .flash38: t("Gemini 3.8 Flash (Recommended)", "Gemini 3.8 Flash (推荐)")
        case .hydrogen: "Gemini 4 Hydrogen"
        case .helium: "Gemini Helium"
        case .neon: "Gemini 4 Neon"
        case .flash: "Gemini 3.5 Flash"
        case .flashLite: "Gemini 3.5 Flash-Lite"
        case .flash25: "Gemini 2.5 Flash"
        case .custom: t("Custom model", "自定义模型")
        }
    }

    func summaryModelSubtitle(_ preset: MeetingSummaryModelPreset) -> String {
        switch preset {
        case .flash38:
            t("Strong structured notes with fast turnaround", "结构化总结质量高且速度较快")
        case .hydrogen:
            t("Fast Gemini 4 reasoning for everyday meeting notes", "适合日常会议记录的快速 Gemini 4 模型")
        case .helium:
            t("Higher-depth Gemini 4 synthesis for complex discussions", "适合复杂讨论的深度 Gemini 4 总结")
        case .neon:
            t("Flagship Gemini 4 reasoning for maximum summary quality", "旗舰 Gemini 4 推理模型，总结质量最高")
        case .flash:
            t("Previous-generation Flash summary model", "上一代 Flash 总结模型")
        case .flashLite:
            t("Lowest-cost lightweight meeting summaries", "成本最低的轻量会议总结")
        case .flash25:
            t("Legacy fallback Flash model", "旧版备选 Flash 模型")
        case .custom:
            t("Enter any Gemini API model ID (e.g. gemini-4-carbon)", "输入任意 Gemini API 模型 ID（如 gemini-4-carbon）")
        }
    }
}
