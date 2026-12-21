import GisprCore
import SwiftUI

struct VocabularyView: View {
    let controller: DictationSessionController

    @Environment(\.colorScheme) private var colorScheme
    @State private var newTerm = ""
    @State private var vocabularyText = ""

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Vocabulary")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                Spacer()

                Text("\(controller.settings.normalizedVocabulary.count) / 1000 terms")
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.textTertiary)
            }

            Text("Custom terms, product names, and acronyms improve recognition accuracy during dictation. Enter one term per line.")
                .font(.system(size: 13))
                .foregroundStyle(theme.textSecondary)

            HStack(spacing: 8) {
                TextField("Add a term (e.g. Gispr, WhisperKit)...", text: $newTerm)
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

                Button("Add") {
                    addSingleTerm()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.pillText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    theme.pillBackground.opacity(trimmedNewTerm.isEmpty ? 0.35 : 1.0),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .buttonStyle(.plain)
                .disabled(trimmedNewTerm.isEmpty)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("All terms")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    if !controller.settings.normalizedVocabulary.isEmpty {
                        Button("Clear all") {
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
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 24)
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
        var settings = controller.settings
        settings.customVocabulary = updated
        controller.updateSettings(settings)
        vocabularyText = updated.joined(separator: "\n")
        newTerm = ""
    }

    private func saveTerms(from rawText: String) {
        let terms = rawText.components(separatedBy: .newlines)
        var settings = controller.settings
        settings.customVocabulary = AppSettings.normalizeVocabulary(terms)
        controller.updateSettings(settings)
    }
}
