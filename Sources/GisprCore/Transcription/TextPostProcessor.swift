import Foundation

public enum TextPostProcessor {
    private static let nonSpeechArtifacts: [String] = [
        "[BLANK_AUDIO]",
        "[Silence]",
        "(silence)",
        "[silence]",
        "(Silence)"
    ]

    private static let exactSilenceHallucinations: Set<String> = [
        "谢谢观看",
        "谢谢观看。",
        "感谢观看",
        "感谢观看。",
        "Thank you for watching.",
        "Thanks for watching!",
        "Thanks for watching."
    ]

    public static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        if text.hasPrefix("```"), text.hasSuffix("```") {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 2 {
                text = lines.dropFirst().dropLast().joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        for artifact in nonSpeechArtifacts {
            text = text.replacingOccurrences(of: artifact, with: "")
        }

        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }

        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !exactSilenceHallucinations.contains(cleaned) else {
            return ""
        }
        return cleaned
    }

    public static func whisperConditioningPrompt(language: String?, vocabulary: [String]) -> String? {
        let terms = AppSettings.normalizeVocabulary(vocabulary, limit: 60)

        switch language {
        case "zh":
            let base = "以下是普通话与英文混合的句子，带有标点符号。"
            guard !terms.isEmpty else { return base }
            return "\(base) 常用词：\(terms.joined(separator: "，"))。"
        case "en":
            guard !terms.isEmpty else { return nil }
            return "Keywords: \(terms.joined(separator: ", "))."
        default:
            guard !terms.isEmpty else { return nil }
            return terms.joined(separator: ", ")
        }
    }
}
