import Foundation

public enum TextPostProcessor {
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

        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func whisperConditioningPrompt(vocabulary: [String]) -> String {
        let base = "以下是普通话与英文混合的句子，带有标点符号。"
        let terms = AppSettings.normalizeVocabulary(vocabulary, limit: 60)
        guard !terms.isEmpty else {
            return base
        }
        return "\(base) 常用词：\(terms.joined(separator: "，"))。"
    }
}
