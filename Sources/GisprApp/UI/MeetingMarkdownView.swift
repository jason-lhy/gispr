import AppKit
import GisprCore
import SwiftUI

struct MeetingMarkdownView: View {
    let markdown: String
    let theme: GisprTheme
    var language: AppLanguage = .english
    var onToggleTask: ((Int) -> Void)? = nil
    var maxWidth: CGFloat? = 760

    private enum Block: Identifiable {
        case heading(id: Int, text: String)
        case paragraph(id: Int, text: String)
        case bullet(id: Int, indentLevel: Int, text: String)
        case numbered(id: Int, indentLevel: Int, marker: String, text: String)
        case task(id: Int, taskIndex: Int, text: String, checked: Bool)
        case codeBlock(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .heading(let id, _),
                 .paragraph(let id, _),
                 .bullet(let id, _, _),
                 .numbered(let id, _, _, _),
                 .task(let id, _, _, _),
                 .codeBlock(let id, _, _):
                return id
            }
        }
    }

    var body: some View {
        let blocks = parseBlocks(markdown)
        VStack(alignment: .leading, spacing: 9) {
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

                case .bullet(_, let indentLevel, let text):
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(indentLevel == 0 ? theme.textTertiary : theme.border)
                            .frame(width: indentLevel == 0 ? 4.5 : 4, height: indentLevel == 0 ? 4.5 : 4)
                            .padding(.top, 7)
                        inlineMarkdownText(text)
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(indentLevel) * 16)

                case .numbered(_, let indentLevel, let marker, let text):
                    HStack(alignment: .top, spacing: 7) {
                        Text(marker)
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(theme.textSecondary)
                            .frame(minWidth: 16, alignment: .trailing)
                        inlineMarkdownText(text)
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(indentLevel) * 16)

                case .task(_, let taskIndex, let text, let checked):
                    if let onToggleTask {
                        Button {
                            onToggleTask(taskIndex)
                        } label: {
                            taskRowContent(text: text, checked: checked)
                        }
                        .buttonStyle(.plain)
                    } else {
                        taskRowContent(text: text, checked: checked)
                    }

                case .codeBlock(_, let languageName, let code):
                    CodeBlockCard(language: languageName, code: code, theme: theme, appLanguage: language)
                }
            }
        }
        .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
    }

    private func taskRowContent(text: String, checked: Bool) -> some View {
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

    private func inlineMarkdownText(_ raw: String) -> Text {
        let normalized = Self.normalizeInlineBoldWhitespace(raw)
        if let attributed = try? AttributedString(
            markdown: normalized,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    /// Fixes Gemini outputs like `**标题： **` where trailing/leading spaces or CJK punctuation break CommonMark bold parsing.
    static func normalizeInlineBoldWhitespace(_ input: String) -> String {
        guard input.contains("**") else { return input }
        let segments = input.components(separatedBy: "`")
        var output: [String] = []
        output.reserveCapacity(segments.count)

        for (index, segment) in segments.enumerated() {
            if index % 2 == 1 {
                output.append(segment)
                continue
            }
            var result = segment
            if let regex = try? NSRegularExpression(pattern: #"\*\*([^\*\n]+?)\*\*"#) {
                let nsRange = NSRange(result.startIndex..<result.endIndex, in: result)
                let matches = regex.matches(in: result, range: nsRange).reversed()
                for match in matches {
                    guard match.numberOfRanges == 2,
                          let fullRange = Range(match.range(at: 0), in: result),
                          let innerRange = Range(match.range(at: 1), in: result) else {
                        continue
                    }
                    let innerTrimmed = result[innerRange].trimmingCharacters(in: .whitespaces)
                    if !innerTrimmed.isEmpty {
                        let hadTrailingSpace = result[innerRange].last?.isWhitespace == true
                        let suffix = hadTrailingSpace ? " " : ""
                        result.replaceSubrange(fullRange, with: "**\(innerTrimmed)**\(suffix)")
                    }
                }
            }
            output.append(result)
        }

        return output.joined(separator: "`")
    }

    private func parseBlocks(_ source: String) -> [Block] {
        var result: [Block] = []
        var taskIndex = 0
        var nextID = 0
        var inCodeBlock = false
        var codeLanguage = ""
        var codeLines: [String] = []

        func flushCodeBlock() {
            result.append(
                .codeBlock(
                    id: nextID,
                    language: codeLanguage,
                    code: codeLines.joined(separator: "\n")
                )
            )
            nextID += 1
            inCodeBlock = false
            codeLanguage = ""
            codeLines.removeAll()
        }

        for rawLine in source.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    flushCodeBlock()
                } else {
                    inCodeBlock = true
                    codeLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLines.removeAll()
                }
                continue
            }

            if inCodeBlock {
                codeLines.append(rawLine)
                continue
            }

            guard !trimmed.isEmpty else { continue }

            let leadingSpaces = rawLine.prefix { $0 == " " || $0 == "\t" }.reduce(0) { sum, ch in
                sum + (ch == "\t" ? 2 : 1)
            }
            let indentLevel = min(2, leadingSpaces / 2)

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
                result.append(.bullet(id: nextID, indentLevel: indentLevel, text: String(trimmed.dropFirst(2))))
            } else if let numbered = Self.parseNumberedListItem(trimmed) {
                result.append(.numbered(id: nextID, indentLevel: indentLevel, marker: numbered.marker, text: numbered.text))
            } else {
                result.append(.paragraph(id: nextID, text: trimmed))
            }
            nextID += 1
        }

        if inCodeBlock {
            flushCodeBlock()
        }

        return result
    }

    private static func parseNumberedListItem(_ line: String) -> (marker: String, text: String)? {
        var digitsEnd = line.startIndex
        while digitsEnd < line.endIndex, line[digitsEnd].isNumber {
            digitsEnd = line.index(after: digitsEnd)
        }
        guard digitsEnd > line.startIndex, digitsEnd < line.endIndex else { return nil }
        let afterDigits = line[digitsEnd...]
        guard afterDigits.hasPrefix(". ") else { return nil }
        let marker = String(line[...digitsEnd])
        let text = String(afterDigits.dropFirst(2))
        return (marker, text)
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    let theme: GisprTheme
    var appLanguage: AppLanguage = .english

    @State private var didCopy = false

    var body: some View {
        let s = AppStrings(language: appLanguage)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? s.t("Snippet", "片段") : language)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.textTertiary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    didCopy = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1400))
                        didCopy = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                        Text(didCopy ? s.t("Copied", "已复制") : s.t("Copy", "复制"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(didCopy ? theme.localBadgeText : theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(theme.surfaceSubtle)

            Rectangle()
                .fill(theme.borderSubtle)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(3.5)
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(theme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}

struct MeetingTranscriptView: View {
    let transcript: String
    var segments: [MeetingTranscriptSegment] = []
    var speakerNames: [String: String] = [:]
    var attendees: [CalendarAttendee] = []
    let theme: GisprTheme
    var language: AppLanguage = .english
    var currentPlaybackTime: TimeInterval? = nil
    var onSeekAudio: ((TimeInterval) -> Void)? = nil
    var onRenameSpeaker: ((String, String) -> Void)? = nil

    @State private var selectedSpeakerFilter: String?
    @State private var renamingTurnID: Int?
    @State private var renameDraft: String = ""

    private struct Turn: Identifiable {
        let id: Int
        let speakerKey: String?
        let source: MeetingSpeakerSource?
        let timestamp: String?
        let startSeconds: TimeInterval?
        let endSeconds: TimeInterval?
        let body: String
    }

    var body: some View {
        let s = AppStrings(language: language)
        let allTurns = buildTurns()
        let speakerOrder = orderedSpeakers(from: allTurns)
        let visibleTurns = selectedSpeakerFilter.map { filter in
            allTurns.filter { $0.speakerKey == filter }
        } ?? allTurns

        VStack(alignment: .leading, spacing: 10) {
            if speakerOrder.count >= 2 {
                speakerFilterBar(speakerOrder: speakerOrder, strings: s)
            }

            ForEach(visibleTurns) { turn in
                let isActiveTurn = isTurnActive(turn, in: allTurns)
                VStack(alignment: .leading, spacing: 5) {
                    if turn.speakerKey != nil || turn.timestamp != nil {
                        HStack(spacing: 8) {
                            if let speakerKey = turn.speakerKey {
                                let label = displayLabel(for: speakerKey, strings: s)
                                let colors = badgeColors(
                                    for: speakerKey,
                                    source: turn.source,
                                    speakerOrder: speakerOrder
                                )
                                speakerBadge(
                                    turnID: turn.id,
                                    speakerKey: speakerKey,
                                    displayLabel: label,
                                    colors: colors,
                                    strings: s
                                )
                            }
                            if let timestamp = turn.timestamp {
                                if let onSeekAudio, let startSeconds = turn.startSeconds {
                                    Button {
                                        onSeekAudio(startSeconds)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 7.5))
                                            Text("[\(timestamp)]")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .monospacedDigit()
                                        }
                                        .foregroundStyle(isActiveTurn ? GisprTheme.accent : theme.textTertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule()
                                                .fill(isActiveTurn ? GisprTheme.accent.opacity(0.14) : theme.surfaceSubtle)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help(s.t("Jump to \(timestamp)", "跳转到 \(timestamp)"))
                                } else {
                                    Text("[\(timestamp)]")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(theme.textTertiary)
                                }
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
                .padding(.horizontal, isActiveTurn ? 8 : 0)
                .padding(.vertical, isActiveTurn ? 6 : 0)
                .padding(.bottom, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isActiveTurn ? theme.selection.opacity(0.55) : .clear)
                )

                if turn.id != visibleTurns.last?.id {
                    Rectangle()
                        .fill(theme.borderSubtle)
                        .frame(height: 1)
                }
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    private func isTurnActive(_ turn: Turn, in allTurns: [Turn]) -> Bool {
        guard let playback = currentPlaybackTime, let start = turn.startSeconds else { return false }
        let nextStart: TimeInterval? = {
            guard let idx = allTurns.firstIndex(where: { $0.id == turn.id }), idx + 1 < allTurns.count else {
                return nil
            }
            return allTurns[idx + 1].startSeconds
        }()
        let upper = turn.endSeconds.map { max($0, start) } ?? nextStart ?? (start + 30)
        return playback >= start && playback < max(upper, start + 0.5)
    }

    private func speakerFilterBar(speakerOrder: [String], strings s: AppStrings) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    selectedSpeakerFilter = nil
                } label: {
                    Text(s.t("All", "全部"))
                        .font(.system(size: 11, weight: selectedSpeakerFilter == nil ? .semibold : .medium))
                        .foregroundStyle(selectedSpeakerFilter == nil ? theme.pillText : theme.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(selectedSpeakerFilter == nil ? theme.pillBackground : theme.surfaceSubtle)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(selectedSpeakerFilter == nil ? .clear : theme.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                ForEach(speakerOrder, id: \.self) { key in
                    let isSelected = selectedSpeakerFilter == key
                    let colors = badgeColors(for: key, source: key == "Me" ? .me : .remote, speakerOrder: speakerOrder)
                    Button {
                        selectedSpeakerFilter = isSelected ? nil : key
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(colors.text)
                                .frame(width: 6, height: 6)
                            Text(displayLabel(for: key, strings: s))
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? colors.text : theme.textSecondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(isSelected ? colors.bg : theme.surfaceSubtle)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? colors.text.opacity(0.45) : theme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func speakerBadge(
        turnID: Int,
        speakerKey: String,
        displayLabel: String,
        colors: (text: Color, bg: Color),
        strings s: AppStrings
    ) -> some View {
        let isPopoverOpen = Binding<Bool>(
            get: { renamingTurnID == turnID },
            set: { open in
                if open {
                    renameDraft = speakerNames[speakerKey] ?? ""
                    renamingTurnID = turnID
                } else if renamingTurnID == turnID {
                    renamingTurnID = nil
                }
            }
        )

        if onRenameSpeaker != nil {
            Button {
                renameDraft = speakerNames[speakerKey] ?? ""
                renamingTurnID = turnID
            } label: {
                HStack(spacing: 4) {
                    Text(displayLabel)
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "pencil")
                        .font(.system(size: 8.5, weight: .semibold))
                        .opacity(0.65)
                }
                .foregroundStyle(colors.text)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(colors.bg, in: Capsule())
            }
            .buttonStyle(.plain)
            .help(s.t("Click to rename speaker", "点击重命名说话人"))
            .popover(isPresented: isPopoverOpen, arrowEdge: .bottom) {
                renamePopoverContent(speakerKey: speakerKey, strings: s)
            }
        } else {
            Text(displayLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colors.text)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(colors.bg, in: Capsule())
        }
    }

    private func renamePopoverContent(speakerKey: String, strings s: AppStrings) -> some View {
        let suggestedAttendees = orderedAttendeeSuggestions(for: speakerKey)
        let hasCustomOverride = (speakerNames[speakerKey]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)

        return VStack(alignment: .leading, spacing: 10) {
            Text(s.t("Rename \"\(speakerKey)\"", "重命名「\(speakerKey)」"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            if !suggestedAttendees.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(s.t("Calendar attendees", "日历参会者"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.textTertiary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(suggestedAttendees, id: \.self) { name in
                                Button(name) {
                                    onRenameSpeaker?(speakerKey, name)
                                    renamingTurnID = nil
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(theme.surfaceSubtle, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(theme.border, lineWidth: 1)
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                TextField(s.t("Custom name", "输入自定义名称"), text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .onSubmit {
                        onRenameSpeaker?(speakerKey, renameDraft)
                        renamingTurnID = nil
                    }

                Button(s.t("Save", "保存")) {
                    onRenameSpeaker?(speakerKey, renameDraft)
                    renamingTurnID = nil
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.pillText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
            }

            if hasCustomOverride {
                Button(s.t("Reset to \(speakerKey)", "恢复为 \(speakerKey)")) {
                    onRenameSpeaker?(speakerKey, "")
                    renamingTurnID = nil
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.textSecondary)
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 260)
    }

    private func orderedAttendeeSuggestions(for speakerKey: String) -> [String] {
        var seen = Set<String>()
        let prioritized: [CalendarAttendee]
        if speakerKey == "Me" {
            prioritized = attendees.filter(\.isSelf) + attendees.filter { !$0.isSelf }
        } else {
            prioritized = attendees.filter { !$0.isSelf } + attendees.filter(\.isSelf)
        }
        return prioritized.compactMap { attendee in
            let name = attendee.preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { return nil }
            return name
        }
    }

    private func displayLabel(for speakerKey: String, strings s: AppStrings) -> String {
        if let mapped = speakerNames[speakerKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mapped.isEmpty {
            return mapped
        }
        if speakerKey == "Me" {
            return s.t("Me", "我")
        }
        if speakerKey == "Others" {
            return s.t("Others", "其他参会者")
        }
        return speakerKey
    }

    private func orderedSpeakers(from turns: [Turn]) -> [String] {
        var seen = Set<String>()
        var hasMe = false
        var remote: [String] = []
        for turn in turns {
            guard let key = turn.speakerKey, !key.isEmpty else { continue }
            if key == "Me" || turn.source == .me {
                hasMe = true
                continue
            }
            if seen.insert(key).inserted {
                remote.append(key)
            }
        }
        return (hasMe ? ["Me"] : []) + remote
    }

    private func badgeColors(
        for speakerKey: String,
        source: MeetingSpeakerSource?,
        speakerOrder: [String]
    ) -> (text: Color, bg: Color) {
        if source == .me || speakerKey == "Me" {
            return (theme.localBadgeText, theme.localBadgeBg)
        }
        let remoteOrder = speakerOrder.filter { $0 != "Me" }
        let slot = remoteOrder.firstIndex(of: speakerKey) ?? 0
        switch slot % 3 {
        case 0:
            return (theme.geminiBadgeText, theme.geminiBadgeBg)
        case 1:
            return (theme.warningText, theme.warningBg)
        default:
            return (theme.dangerText, theme.dangerBg)
        }
    }

    private func buildTurns() -> [Turn] {
        if !segments.isEmpty {
            return segments.enumerated().map { idx, segment in
                Turn(
                    id: idx,
                    speakerKey: segment.speakerKey,
                    source: segment.source,
                    timestamp: MeetingRecord.formatDuration(segment.startSeconds),
                    startSeconds: segment.startSeconds,
                    endSeconds: segment.endSeconds,
                    body: segment.text
                )
            }
        }
        return parseTurns(transcript)
    }

    private func parseTimestampSeconds(_ raw: String?) -> TimeInterval? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return nil
    }

    private func parseTurns(_ raw: String) -> [Turn] {
        var turns: [Turn] = []
        var activeTimestamp: String?
        var nextID = 0
        let knownNames = Set(speakerNames.keys.map { $0.lowercased() } + speakerNames.values.map { $0.lowercased() })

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

            let parsedSeconds = parseTimestampSeconds(activeTimestamp)
            if let colonRange = content.range(of: ":") ?? content.range(of: "："),
               content.distance(from: content.startIndex, to: colonRange.lowerBound) <= 28 {
                let candidateSpeaker = String(content[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let lower = candidateSpeaker.lowercased()
                let isRecognizedSpeaker = lower == "me"
                    || candidateSpeaker == "我"
                    || lower == "others"
                    || candidateSpeaker == "其他参会者"
                    || lower.hasPrefix("speaker")
                    || lower.hasPrefix("participant")
                    || candidateSpeaker.hasPrefix("说话人")
                    || knownNames.contains(lower)
                if isRecognizedSpeaker {
                    let body = String(content[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let source: MeetingSpeakerSource = (lower == "me" || candidateSpeaker == "我") ? .me : .remote
                    turns.append(
                        Turn(
                            id: nextID,
                            speakerKey: candidateSpeaker,
                            source: source,
                            timestamp: activeTimestamp,
                            startSeconds: parsedSeconds,
                            endSeconds: nil,
                            body: body
                        )
                    )
                    nextID += 1
                    continue
                }
            }

            turns.append(
                Turn(
                    id: nextID,
                    speakerKey: nil,
                    source: nil,
                    timestamp: activeTimestamp,
                    startSeconds: parsedSeconds,
                    endSeconds: nil,
                    body: content
                )
            )
            nextID += 1
        }

        return turns
    }
}
