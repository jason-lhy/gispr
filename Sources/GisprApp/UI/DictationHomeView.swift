import AppKit
import GisprCore
import SwiftUI

struct DictationHomeView: View {
    let controller: DictationSessionController

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchText = ""
    @State private var filter: HistoryFilter = .all
    @State private var copiedEntryID: UUID?

    private enum HistoryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case gemini = "Gemini"
        case local = "Local"

        var id: String { rawValue }
    }

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let hPad: CGFloat = width < 640 ? 16 : 28
            let topPad: CGFloat = width < 640 ? 20 : 28
            let isCompact = width < 580

            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    header(isCompact: isCompact)
                        .frame(maxWidth: 860, alignment: .leading)
                        .padding(.horizontal, hPad)
                        .padding(.top, topPad)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity, alignment: .center)

                    searchAndFilterBar(isCompact: isCompact)
                        .frame(maxWidth: 860, alignment: .leading)
                        .padding(.horizontal, hPad)
                        .padding(.bottom, controller.history.isEmpty ? 14 : 10)
                        .frame(maxWidth: .infinity, alignment: .center)

                    if !controller.history.isEmpty {
                        historyMetaBar
                            .frame(maxWidth: 860, alignment: .leading)
                            .padding(.horizontal, hPad)
                            .padding(.bottom, 10)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }

                    if let failed = controller.lastFailedDictation {
                        failedBanner(failed)
                            .frame(maxWidth: 860, alignment: .leading)
                            .padding(.horizontal, hPad)
                            .padding(.bottom, 12)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }

                    feedContent(hPad: hPad)
                }

                floatingStudioPill
                    .padding(.bottom, 22)
            }
        }
    }

    private func header(isCompact: Bool) -> some View {
        let maxPills = isCompact ? 1 : 3
        return HStack(alignment: .center, spacing: 10) {
            Text(s.t("Dictation", "听写"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)

            HStack(spacing: 5) {
                ForEach(controller.settings.hotkeys.prefix(maxPills), id: \.self) { binding in
                    KeycapPill(label: binding.shortLabel, theme: theme)
                }
                if controller.settings.hotkeys.count > maxPills {
                    Text("+\(controller.settings.hotkeys.count - maxPills)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.textTertiary)
                }
            }

            Spacer()

            EngineModeSegmentedControl(
                selected: controller.settings.engineMode,
                theme: theme,
                language: controller.settings.appLanguage
            ) { mode in
                controller.setEngineMode(mode)
            }
            .help(s.t("Dictation engine (independent from Meetings)", "听写引擎（独立于会议）"))
        }
    }

    private var historyMetaBar: some View {
        HStack(spacing: 12) {
            Text(s.t(
                "\(controller.history.count) notes · \(totalCharacterCount) chars",
                "\(controller.history.count) 条记录 · \(totalCharacterCount) 字"
            ))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(theme.textTertiary)

            Spacer()

            Button(s.t("Re-paste last", "重新粘贴上一条")) {
                controller.repasteLastDictation()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.textSecondary)
            .buttonStyle(.plain)

            Button(s.t("Clear all", "清空")) {
                controller.clearHistory()
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.textSecondary)
            .buttonStyle(.plain)
        }
    }

    private var totalCharacterCount: Int {
        controller.history.reduce(0) { $0 + $1.text.count }
    }

    @ViewBuilder
    private func searchAndFilterBar(isCompact: Bool) -> some View {
        let searchBox = HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(theme.textTertiary)
            TextField(s.t("Search dictations...", "搜索听写记录..."), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textPrimary)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(theme.border, lineWidth: 1)
        )

        let filterPills = HStack(spacing: 4) {
            ForEach(HistoryFilter.allCases) { item in
                let isSelected = filter == item
                Button {
                    filter = item
                } label: {
                    Text(filterLabel(item))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(
                            Capsule()
                                .fill(isSelected ? theme.selection : .clear)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? theme.border : .clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }

        if isCompact {
            VStack(alignment: .leading, spacing: 8) {
                searchBox
                filterPills
            }
        } else {
            HStack(spacing: 10) {
                searchBox
                filterPills
            }
        }
    }

    private func failedBanner(_ failed: FailedDictation) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(theme.warningText)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: s.t("Unsent recording (%.1fs)", "未发送录音 (%.1fs)"), failed.clip.durationSeconds))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(failed.errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button(s.t("Retry", "重试")) {
                controller.retryLastFailedDictation()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.pillText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(theme.pillBackground, in: RoundedRectangle(cornerRadius: 6))
            .buttonStyle(.plain)

            Button(s.t("Dismiss", "忽略")) {
                controller.dismissFailedDictation()
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.textSecondary)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(theme.warningBg, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(theme.warningBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func feedContent(hPad: CGFloat) -> some View {
        let entries = filteredHistory

        if controller.history.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                StudioPillLogoMark()
                Text(s.t("Ready to dictate", "准备就绪，开始听写"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(s.t(
                    "Hold \(controller.settings.hotkeysSummary) to dictate, double-tap for hands-free, or press Record below.",
                    "按住 \(controller.settings.hotkeysSummary) 说话，双击进入免提模式，或点击下方开始录音。"
                ))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                Spacer()
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 76)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Text(s.t("No matching dictations", "没有匹配的听写记录"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(s.t("Try clearing your search or switching the engine filter.", "尝试清空搜索关键词或切换引擎筛选。"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 76)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        historyCard(entry)
                    }
                }
                .frame(maxWidth: 860, alignment: .leading)
                .padding(.horizontal, hPad)
                .padding(.top, 2)
                .padding(.bottom, 92)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func historyCard(_ entry: HistoryEntry) -> some View {
        let isLocal = entry.backend == .local
        let isCopied = copiedEntryID == entry.id

        return VStack(alignment: .leading, spacing: 10) {
            Text(entry.text)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .foregroundStyle(theme.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Text(entry.createdAt, style: .time)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(theme.textTertiary)

                Text(isLocal ? s.t("Local", "本地") : "Gemini")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isLocal ? theme.localBadgeText : theme.geminiBadgeText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        isLocal ? theme.localBadgeBg : theme.geminiBadgeBg,
                        in: Capsule()
                    )

                Text(LocalWhisperModelPreset.displayModelLabel(for: entry.modelID))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)

                Text(String(format: "%.1fs · %.2fs", entry.audioDurationSeconds, entry.latencySeconds))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(theme.textTertiary)

                Spacer()

                Button {
                    copyEntry(entry)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5))
                        Text(isCopied ? s.t("Copied", "已复制") : s.t("Copy", "复制"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isCopied ? theme.localBadgeText : theme.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    controller.deleteHistoryEntry(id: entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help(s.t("Delete entry", "删除记录"))
            }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var floatingStudioPill: some View {
        switch controller.state {
        case .recording(_, let startedAt):
            TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                HStack(spacing: 10) {
                    Circle()
                        .fill(GisprTheme.accent)
                        .frame(width: 8, height: 8)

                    DictationBarsView(level: controller.audioLevel, color: theme.pillText)

                    Text(formatElapsed(elapsed))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.pillText.opacity(0.88))
                        .frame(minWidth: 34, alignment: .trailing)

                    Rectangle()
                        .fill(theme.pillText.opacity(0.2))
                        .frame(width: 1, height: 14)

                    Button {
                        controller.stopFromUI()
                    } label: {
                        Text(s.t("Stop", "停止"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(GisprTheme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        controller.cancel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.pillText.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(theme.pillText.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Cancel (Esc)", "取消 (Esc)"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(theme.pillBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(theme.pillBorder, lineWidth: 1)
                )
            }

        case .transcribing:
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                    .tint(theme.pillText)
                Text(s.t("Transcribing...", "转写中..."))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.pillText)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(theme.pillBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(theme.pillBorder, lineWidth: 1)
            )

        case .injecting:
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                    .tint(theme.pillText)
                Text(s.t("Pasting...", "粘贴中..."))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.pillText)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(theme.pillBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(theme.pillBorder, lineWidth: 1)
            )

        case .idle, .completed, .failed:
            Button {
                controller.toggleHandsFreeRecording()
            } label: {
                HStack(spacing: 9) {
                    Circle()
                        .fill(GisprTheme.accent)
                        .frame(width: 8, height: 8)
                    Text(s.t("Record", "录音"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.pillText)
                    if let primary = controller.settings.hotkeys.first {
                        Text(primary.shortLabel)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.pillText.opacity(0.62))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(theme.pillBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(theme.pillBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var filteredHistory: [HistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return controller.history.filter { entry in
            switch filter {
            case .all: break
            case .gemini: guard entry.backend == .gemini else { return false }
            case .local: guard entry.backend == .local else { return false }
            }
            guard !query.isEmpty else { return true }
            return entry.text.lowercased().contains(query) || entry.modelID.lowercased().contains(query)
        }
    }

    private func copyEntry(_ entry: HistoryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        copiedEntryID = entry.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            if copiedEntryID == entry.id {
                copiedEntryID = nil
            }
        }
    }

    private func filterLabel(_ filter: HistoryFilter) -> String {
        switch filter {
        case .all: s.t("All", "全部")
        case .gemini: "Gemini"
        case .local: s.t("Local", "本地")
        }
    }

    private func formatElapsed(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct DictationBarsView: View {
    let level: Float
    let color: Color
    private let multipliers: [CGFloat] = [0.5, 0.9, 1.0, 0.78, 0.45]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<multipliers.count, id: \.self) { index in
                let normalized = CGFloat(max(0.15, min(1.0, level)))
                let height = 4 + (12 * normalized * multipliers[index])
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(color)
                    .frame(width: 2.5, height: height)
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 16)
    }
}
