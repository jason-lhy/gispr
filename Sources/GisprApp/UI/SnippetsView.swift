import GisprCore
import SwiftUI

struct SnippetsView: View {
    let controller: DictationSessionController

    @Environment(\.colorScheme) private var colorScheme
    @State private var triggerDraft = ""
    @State private var replacementDraft = ""

    private var theme: GisprTheme { GisprTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Snippets")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                Spacer()

                Text("\(controller.settings.snippets.count) rules")
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.textTertiary)
            }

            Text("Automatically replace recurring misrecognitions or expand short spoken phrases across both Gemini and Local engines.")
                .font(.system(size: 13))
                .foregroundStyle(theme.textSecondary)

            HStack(spacing: 8) {
                TextField("When I say...", text: $triggerDraft)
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
                    .frame(maxWidth: 200)
                    .onSubmit {
                        addSnippet()
                    }

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.textTertiary)

                TextField("Replace with...", text: $replacementDraft)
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

                Button("Add") {
                    addSnippet()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.pillText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    theme.pillBackground.opacity(canAdd ? 1.0 : 0.35),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .buttonStyle(.plain)
                .disabled(!canAdd)
            }

            if controller.settings.snippets.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.title2)
                        .foregroundStyle(theme.textTertiary)
                    Text("No snippets yet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text("Examples: \"出发\" → \"触发\" for recurring fixes, or \"my email\" → \"you@example.com\" for instant expansion.")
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
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 24)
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
            .help("Delete snippet")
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

        var updated = controller.settings
        updated.snippets.insert(TextSnippet(trigger: trigger, replacement: replacementDraft), at: 0)
        controller.updateSettings(updated)
        triggerDraft = ""
        replacementDraft = ""
    }

    private func deleteSnippet(id: UUID) {
        var updated = controller.settings
        updated.snippets.removeAll { $0.id == id }
        controller.updateSettings(updated)
    }

    private func toggleBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: {
                controller.settings.snippets.first { $0.id == id }?.isEnabled ?? false
            },
            set: { newValue in
                var updated = controller.settings
                if let index = updated.snippets.firstIndex(where: { $0.id == id }) {
                    updated.snippets[index].isEnabled = newValue
                    controller.updateSettings(updated)
                }
            }
        )
    }
}
