import GisprCore
import SwiftUI

struct VocabularyView: View {
    let controller: DictationSessionController

    @Environment(\.colorScheme) private var colorScheme
    @State private var newTerm = ""
    @State private var vocabularyText = ""

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }
    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        GeometryReader { proxy in
            let hPad: CGFloat = proxy.size.width < 640 ? 16 : 28
            let topPad: CGFloat = proxy.size.width < 640 ? 20 : 28

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.destinationTitle(.vocabulary))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Spacer()

                    Text(s.t(
                        "\(controller.settings.normalizedVocabulary.count) / 1000 terms",
                        "\(controller.settings.normalizedVocabulary.count) / 1000 个词条"
                    ))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.textTertiary)
                }

                Text(s.t(
                    "Custom terms, product names, and acronyms improve recognition accuracy during dictation. Enter one term per line.",
                    "自定义术语、产品名和缩写可提高听写识别准确率。每行输入一个词条。"
                ))
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)

                HStack(spacing: 8) {
                    TextField(s.t("Add a term (e.g. Gispr, WhisperKit)...", "添加词条（如 Gispr、WhisperKit）..."), text: $newTerm)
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
                            addSingleTerm()
                        }

                    Button(s.t("Add", "添加")) {
                        addSingleTerm()
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.pillText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        theme.pillBackground.opacity(trimmedNewTerm.isEmpty ? 0.35 : 1.0),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .buttonStyle(.plain)
                    .disabled(trimmedNewTerm.isEmpty)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(s.t("All terms", "全部词条"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        if !controller.settings.normalizedVocabulary.isEmpty {
                            Button(s.t("Clear all", "清空")) {
                                vocabularyText = ""
                                saveTerms(from: "")
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary)
                            .buttonStyle(.plain)
                        }
                    }

                    TextEditor(text: $vocabularyText)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(theme.border, lineWidth: 1)
                        )
                        .onChange(of: vocabularyText) { _, newValue in
                            saveTerms(from: newValue)
                        }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, hPad)
            .padding(.top, topPad)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            vocabularyText = controller.settings.customVocabulary.joined(separator: "\n")
        }
    }

    private var trimmedNewTerm: String {
        newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addSingleTerm() {
        let term = trimmedNewTerm
        guard !term.isEmpty else { return }
        let updated = AppSettings.normalizeVocabulary(controller.settings.customVocabulary + [term])
        controller.updateSettings { $0.customVocabulary = updated }
        vocabularyText = updated.joined(separator: "\n")
        newTerm = ""
    }

    private func saveTerms(from rawText: String) {
        let terms = rawText.components(separatedBy: .newlines)
        controller.updateSettings { $0.customVocabulary = AppSettings.normalizeVocabulary(terms) }
    }
}
