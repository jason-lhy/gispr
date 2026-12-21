import SwiftUI

struct MeetingMarkdownView: View {
    let markdown: String
    let theme: GisprTheme
    let onToggleTask: (Int) -> Void

    private enum Block: Identifiable {
        case heading(id: Int, text: String)
        case paragraph(id: Int, text: String)
        case bullet(id: Int, text: String)
        case task(id: Int, taskIndex: Int, text: String, checked: Bool)

        var id: Int {
            switch self {
            case .heading(let id, _),
                 .paragraph(let id, _),
                 .bullet(let id, _),
                 .task(let id, _, _, _):
                return id
            }
        }
    }

    var body: some View {
        let blocks = parseBlocks(markdown)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let text):
                    Text(text.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(theme.textTertiary)
                        .padding(.top, 6)

                case .paragraph(_, let text):
                    inlineMarkdownText(text)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)

                case .bullet(_, let text):
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(theme.textTertiary)
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 7)
                        inlineMarkdownText(text)
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                    }

                case .task(_, let taskIndex, let text, let checked):
                    Button {
                        onToggleTask(taskIndex)
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 14))
                                .foregroundStyle(checked ? theme.localBadgeText : theme.textTertiary)
                                .padding(.top, 1)

                            inlineMarkdownText(text)
                                .font(.system(size: 13))
                                .lineSpacing(3)
                                .strikethrough(checked)
                                .foregroundStyle(checked ? theme.textTertiary : theme.textPrimary)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(theme.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: 660, alignment: .leading)
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    private func parseBlocks(_ source: String) -> [Block] {
        var result: [Block] = []
        var taskIndex = 0
        var nextID = 0

        for rawLine in source.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("### ") {
                result.append(.heading(id: nextID, text: String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                result.append(.heading(id: nextID, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                result.append(.heading(id: nextID, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                result.append(.task(id: nextID, taskIndex: taskIndex, text: String(trimmed.dropFirst(6)), checked: false))
                taskIndex += 1
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("* [x] ")
                        || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [X] ") {
                result.append(.task(id: nextID, taskIndex: taskIndex, text: String(trimmed.dropFirst(6)), checked: true))
                taskIndex += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                result.append(.bullet(id: nextID, text: String(trimmed.dropFirst(2))))
            } else {
                result.append(.paragraph(id: nextID, text: trimmed))
            }
            nextID += 1
        }

        return result
    }
}

struct MeetingTranscriptView: View {
    let transcript: String
    let theme: GisprTheme

    private struct Turn: Identifiable {
        let id: Int
        let speaker: String?
        let timestamp: String?
        let body: String
    }

    var body: some View {
        let turns = parseTurns(transcript)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(turns) { turn in
                VStack(alignment: .leading, spacing: 5) {
                    if turn.speaker != nil || turn.timestamp != nil {
                        HStack(spacing: 8) {
                            if let speaker = turn.speaker {
                                let colors = badgeColors(for: speaker)
                                Text(speaker)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(colors.text)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(colors.bg, in: Capsule())
                            }
                            if let timestamp = turn.timestamp {
                                Text("[\(timestamp)]")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.textTertiary)
                            }
                        }
                    }

                    Text(turn.body)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 10)

                if turn.id != turns.last?.id {
                    Rectangle()
                        .fill(theme.borderSubtle)
                        .frame(height: 1)
                }
            }
        }
        .frame(maxWidth: 660, alignment: .leading)
    }

    private func badgeColors(for speaker: String) -> (text: Color, bg: Color) {
        if speaker.contains("2") {
            return (theme.localBadgeText, theme.localBadgeBg)
        }
        if speaker.contains("3") || speaker.contains("4") {
            return (theme.warningText, theme.warningBg)
        }
        return (theme.geminiBadgeText, theme.geminiBadgeBg)
    }

    private func parseTurns(_ raw: String) -> [Turn] {
        var turns: [Turn] = []
        var activeTimestamp: String?
        var nextID = 0

        for block in raw.components(separatedBy: "\n\n") {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            var content = trimmed
            if content.hasPrefix("["),
               let closing = content.firstIndex(of: "]") {
                let ts = String(content[content.index(after: content.startIndex)..<closing])
                if ts.contains(":") {
                    activeTimestamp = ts
                    content = content[content.index(after: closing)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            guard !content.isEmpty else { continue }

            if let colonRange = content.range(of: ":"),
               content.distance(from: content.startIndex, to: colonRange.lowerBound) <= 24 {
                let candidateSpeaker = String(content[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                if candidateSpeaker.lowercased().hasPrefix("speaker") || candidateSpeaker.hasPrefix("说话人") {
                    let body = String(content[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    turns.append(Turn(id: nextID, speaker: candidateSpeaker, timestamp: activeTimestamp, body: body))
                    nextID += 1
                    continue
                }
            }

            turns.append(Turn(id: nextID, speaker: nil, timestamp: activeTimestamp, body: content))
            nextID += 1
        }

        return turns
    }
}
