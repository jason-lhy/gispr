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

    public static func format(
        _ raw: String,
        snippets: [TextSnippet] = [],
        autoSpaceCJKAndLatin: Bool = false,
        stripTrailingPeriodForShortText: Bool = false,
        appStyle: AppContextStyle = .neutral
    ) -> String {
        var result = clean(raw)
        guard !result.isEmpty else { return "" }

        let activeSnippets = snippets
            .filter { $0.isEnabled && !$0.trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.trigger.count > $1.trigger.count }

        for snippet in activeSnippets {
            let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            if isASCIIOnly(trigger) {
                let escaped = NSRegularExpression.escapedPattern(for: trigger)
                let pattern = "(?i)(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    let range = NSRange(result.startIndex..<result.endIndex, in: result)
                    result = regex.stringByReplacingMatches(
                        in: result,
                        range: range,
                        withTemplate: NSRegularExpression.escapedTemplate(for: snippet.replacement)
                    )
                }
            } else {
                result = result.replacingOccurrences(
                    of: trigger,
                    with: snippet.replacement,
                    options: [.caseInsensitive]
                )
            }
        }

        if autoSpaceCJKAndLatin {
            result = addCJKAndLatinSpacing(result)
        }

        let shouldStripTrailingPeriod = stripTrailingPeriodForShortText || appStyle == .chat
        if shouldStripTrailingPeriod {
            result = removeTrailingPeriodIfShortSingleSentence(result)
        } else if appStyle == .code,
                  !result.contains("\n"),
                  result.count <= 80,
                  result.hasSuffix("。") {
            result = String(result.dropLast())
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isASCIIOnly(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.isASCII }
    }

    private static func addCJKAndLatinSpacing(_ text: String) -> String {
        var result = text
        let patterns = [
            "([\\p{Han}])([A-Za-z0-9])",
            "([A-Za-z0-9])([\\p{Han}])"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1 $2")
        }
        return result
    }

    private static func removeTrailingPeriodIfShortSingleSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\n"),
              trimmed.count <= 40 else {
            return trimmed
        }

        let body = trimmed.dropLast()
        let terminators: Set<Character> = ["。", "！", "？", "!", "?"]
        if body.contains(where: { terminators.contains($0) }) {
            return trimmed
        }

        if trimmed.hasSuffix("。") {
            return String(body)
        }

        if trimmed.hasSuffix("."), !trimmed.hasSuffix("..") {
            let abbrPattern = "(?:\\b[A-Za-z]\\.[A-Za-z]|\\bv?\\d+\\.\\d+)\\.$"
            if let regex = try? NSRegularExpression(pattern: abbrPattern) {
                let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
                if regex.firstMatch(in: trimmed, range: range) != nil {
                    return trimmed
                }
            }
            return String(body)
        }

        return trimmed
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
