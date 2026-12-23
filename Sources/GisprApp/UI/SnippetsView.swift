import GisprCore
import SwiftUI

struct SnippetsView: View {
    let controller: DictationSessionController

    @Environment(\.colorScheme) private var colorScheme
    @State private var triggerDraft = ""
    @State private var replacementDraft = ""

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        GeometryReader { proxy in
            let hPad: CGFloat = proxy.size.width < 640 ? 16 : 28
            let topPad: CGFloat = proxy.size.width < 640 ? 20 : 28
            let isCompact = proxy.size.width < 580

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.destinationTitle(.snippets))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Spacer()

                    Text(s.t("\(controller.settings.snippets.count) rules", "\(controller.settings.snippets.count) 条规则"))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.textTertiary)
                }

                Text(s.t(
                    "Automatically replace recurring misrecognitions or expand short spoken phrases across both Gemini and Local engines.",
                    "在 Gemini 和本地引擎中自动替换高频误识别词，或展开常用口语短语。"
                ))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)

                let triggerField = TextField(s.t("When I say...", "当我说到..."), text: $triggerDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .onSubmit {
                        addSnippet()
                    }

                let replacementField = TextField(s.t("Replace with...", "替换为..."), text: $replacementDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .onSubmit {
                        addSnippet()
                    }

                let addButton = Button(s.t("Add", "添加")) {
                    addSnippet()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.pillText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    theme.pillBackground.opacity(canAdd ? 1.0 : 0.35),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .buttonStyle(.plain)
                .disabled(!canAdd)

                if isCompact {
                    VStack(alignment: .trailing, spacing: 8) {
                        HStack(spacing: 8) {
                            triggerField
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.textTertiary)
                            replacementField
                        }
                        addButton
                    }
                } else {
                    HStack(spacing: 8) {
                        triggerField
                            .frame(maxWidth: 220)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.textTertiary)
                        replacementField
                        addButton
                    }
                }

                if controller.settings.snippets.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.title2)
                            .foregroundStyle(theme.textTertiary)
                        Text(s.t("No snippets yet", "暂无替换规则"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text(s.t(
                            "Examples: \"teh\" -> \"the\" for recurring fixes, or \"my email\" -> \"you@example.com\" for instant expansion.",
                            "例如：把误识别的 \"出发\" 替换为 \"触发\"，或把 \"my email\" 展开为 \"you@example.com\"。"
                        ))
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(controller.settings.snippets) { snippet in
                                snippetRow(snippet)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, hPad)
            .padding(.top, topPad)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func snippetRow(_ snippet: TextSnippet) -> some View {
        HStack(spacing: 10) {
            Text(snippet.trigger)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(snippet.isEnabled ? theme.textPrimary : theme.textTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(theme.border, lineWidth: 1)
                )

            Image(systemName: "arrow.right")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.textTertiary)

            Text(snippet.replacement)
                .font(.system(size: 13))
                .foregroundStyle(snippet.isEnabled ? theme.textPrimary : theme.textTertiary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: toggleBinding(for: snippet.id))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()

            Button {
                deleteSnippet(id: snippet.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help(s.t("Delete snippet", "删除规则"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private var canAdd: Bool {
        !triggerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func addSnippet() {
        let trigger = triggerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trigger.isEmpty else { return }

        controller.updateSettings {
            $0.snippets.insert(TextSnippet(trigger: trigger, replacement: replacementDraft), at: 0)
        }
        triggerDraft = ""
        replacementDraft = ""
    }

    private func deleteSnippet(id: UUID) {
        controller.updateSettings { $0.snippets.removeAll { $0.id == id } }
    }

    private func toggleBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: {
                controller.settings.snippets.first { $0.id == id }?.isEnabled ?? false
            },
            set: { newValue in
                controller.updateSettings { settings in
                    if let index = settings.snippets.firstIndex(where: { $0.id == id }) {
                        settings.snippets[index].isEnabled = newValue
                    }
                }
            }
        )
    }
}
