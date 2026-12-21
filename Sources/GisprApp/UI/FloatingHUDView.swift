import GisprCore
import SwiftUI

struct FloatingHUDView: View {
    let controller: DictationSessionController

    private var s: AppStrings { AppStrings(language: controller.settings.appLanguage) }

    var body: some View {
        Group {
            switch controller.state {
            case .idle:
                EmptyView()
            case .recording(let mode, let startedAt):
                recordingPill(mode: mode, startedAt: startedAt)
            case .transcribing:
                statusPill {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(s.t("Transcribing...", "转写中..."))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                }
            case .injecting:
                statusPill {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(s.t("Pasting...", "粘贴中..."))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                }
            case .completed(_, let copiedOnly, let latency, let backend, let usedFallback):
                statusPill {
                    Image(systemName: copiedOnly ? "doc.on.clipboard.fill" : "checkmark.circle.fill")
                        .foregroundStyle(copiedOnly ? .yellow : .green)
                    Text(completionLabel(copiedOnly: copiedOnly, backend: backend, usedFallback: usedFallback))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                    Text(String(format: "%.1fs", latency))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
            case .failed(let message):
                statusPill {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if controller.lastFailedDictation != nil {
                        Button(s.t("Retry", "重试")) {
                            controller.retryLastFailedDictation()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.2), in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .fixedSize()
        .padding(8)
    }

    private func recordingPill(mode: RecordingMode, startedAt: Date) -> some View {
        TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
            statusPill {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)

                WaveformBarsView(level: controller.audioLevel)

                if controller.activeSelectionLength > 0 {
                    Text(s.t("Edit selection", "编辑选中文字"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFFB86C))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(hex: 0xFFB86C).opacity(0.18), in: Capsule())
                }

                Text(formatElapsed(elapsed))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(minWidth: 36, alignment: .trailing)

                if mode == .handsFree {
                    Divider()
                        .frame(height: 14)
                        .overlay(.white.opacity(0.25))

                    Button {
                        controller.stopFromUI()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(.red.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Stop and transcribe", "停止并转写"))

                    Button {
                        controller.cancel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 22, height: 22)
                            .background(.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(s.t("Cancel (Esc)", "取消 (Esc)"))
                }
            }
        }
    }

    private func statusPill<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            Capsule()
                .fill(Color.black.opacity(0.82))
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
        }
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func completionLabel(copiedOnly: Bool, backend: TranscriptionBackend, usedFallback: Bool) -> String {
        if copiedOnly {
            return backend == .local ? s.t("Copied (Local)", "已复制（本地）") : s.t("Copied to clipboard", "已复制到剪贴板")
        }
        if usedFallback {
            return s.t("Pasted (Local fallback)", "已粘贴（本地回退）")
        }
        return backend == .local ? s.t("Pasted (Local)", "已粘贴（本地）") : s.t("Pasted", "已粘贴")
    }
}

private struct WaveformBarsView: View {
    let level: Float
    private let multipliers: [CGFloat] = [0.45, 0.72, 1.0, 0.85, 1.0, 0.70, 0.42]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<multipliers.count, id: \.self) { index in
                let normalized = CGFloat(max(0.12, min(1.0, level)))
                let barHeight = 4 + (16 * normalized * multipliers[index])
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.white)
                    .frame(width: 3, height: barHeight)
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
        .frame(height: 20)
    }
}
