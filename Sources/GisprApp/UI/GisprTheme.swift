import GisprCore
import SwiftUI

struct GisprTheme {
    let colorScheme: ColorScheme

    private var isDark: Bool { colorScheme == .dark }

    var canvas: Color {
        isDark ? Color(hex: 0x171614) : Color(hex: 0xFAF8F3)
    }

    var sidebar: Color {
        isDark ? Color(hex: 0x121110) : Color(hex: 0xF3EFE6)
    }

    var surface: Color {
        isDark ? Color(hex: 0x1F1D1A) : Color(hex: 0xFFFFFF)
    }

    var surfaceSubtle: Color {
        isDark ? Color(hex: 0x1A1816) : Color(hex: 0xF5F1E8)
    }

    var selection: Color {
        isDark ? Color(hex: 0x2B2823) : Color(hex: 0xE8E1D3)
    }

    var hover: Color {
        isDark ? Color(hex: 0x23201C) : Color(hex: 0xECE6DA)
    }

    var border: Color {
        isDark ? Color(hex: 0x302C27) : Color(hex: 0xE2DBD0)
    }

    var borderSubtle: Color {
        isDark ? Color(hex: 0x26231F) : Color(hex: 0xECE6DC)
    }

    var textPrimary: Color {
        isDark ? Color(hex: 0xF4F0E8) : Color(hex: 0x1C1A17)
    }

    var textSecondary: Color {
        isDark ? Color(hex: 0xA8A196) : Color(hex: 0x625C53)
    }

    var textTertiary: Color {
        isDark ? Color(hex: 0x756F66) : Color(hex: 0x8D867B)
    }

    var pillBackground: Color {
        isDark ? Color(hex: 0x0C0B0A) : Color(hex: 0x171614)
    }

    var pillBorder: Color {
        isDark ? Color(hex: 0x3D3932) : Color(hex: 0x33302B)
    }

    var pillText: Color {
        isDark ? Color(hex: 0xF4F0E8) : Color(hex: 0xFAF8F3)
    }

    static let accent = Color(hex: 0xFF453A)

    var geminiBadgeText: Color {
        isDark ? Color(hex: 0x8AB4F8) : Color(hex: 0x2B59A2)
    }

    var geminiBadgeBg: Color {
        isDark ? Color(hex: 0x223047) : Color(hex: 0xE9F0FB)
    }

    var localBadgeText: Color {
        isDark ? Color(hex: 0x87CFA0) : Color(hex: 0x2B6A45)
    }

    var localBadgeBg: Color {
        isDark ? Color(hex: 0x1E3326) : Color(hex: 0xE7F3EC)
    }

    var warningText: Color {
        isDark ? Color(hex: 0xF0B25A) : Color(hex: 0x9A5A0A)
    }

    var warningBg: Color {
        isDark ? Color(hex: 0x332718) : Color(hex: 0xFBF1E1)
    }

    var warningBorder: Color {
        isDark ? Color(hex: 0x523E23) : Color(hex: 0xEED8B4)
    }

    var dangerText: Color {
        isDark ? Color(hex: 0xFF7B73) : Color(hex: 0xB82E26)
    }

    var dangerBg: Color {
        isDark ? Color(hex: 0x351D1B) : Color(hex: 0xFCECEB)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

struct StudioPillLogoMark: View {
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 3 : 5) {
            Circle()
                .fill(GisprTheme.accent)
                .frame(width: compact ? 5 : 7, height: compact ? 5 : 7)

            HStack(spacing: compact ? 1.5 : 2.5) {
                bar(height: compact ? 5 : 8)
                bar(height: compact ? 9 : 14)
                bar(height: compact ? 6.5 : 10)
            }
        }
        .padding(.horizontal, compact ? 6 : 10)
        .padding(.vertical, compact ? 4 : 7)
        .background(Color(hex: 0x171614), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color(hex: 0x3A3630), lineWidth: 1)
        )
    }

    private func bar(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(Color(hex: 0xFAF8F3))
            .frame(width: compact ? 1.8 : 2.6, height: height)
    }
}

struct KeycapPill: View {
    let label: String
    let theme: GisprTheme

    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
    }
}

struct EngineModeSegmentedControl: View {
    let selected: TranscriptionEngineMode
    let theme: GisprTheme
    var language: AppLanguage = .english
    let onSelect: (TranscriptionEngineMode) -> Void

    var body: some View {
        let s = AppStrings(language: language)
        HStack(spacing: 2) {
            ForEach(TranscriptionEngineMode.allCases) { mode in
                let isSelected = selected == mode
                Button {
                    onSelect(mode)
                } label: {
                    Text(s.engineShortLabel(mode))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.textPrimary : theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isSelected ? theme.surface : .clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(isSelected ? theme.border : .clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(theme.borderSubtle, lineWidth: 1)
        )
    }
}
