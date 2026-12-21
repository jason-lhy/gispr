import Foundation

public enum AppContextStyle: String, Codable, Equatable, Sendable {
    case chat
    case code
    case document
    case neutral

    private static let chatBundleIDs: Set<String> = [
        "com.tencent.xinWeChat",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "ru.keepcoder.Telegram",
        "com.apple.MobileSMS",
        "net.whatsapp.WhatsApp",
        "com.electron.lark",
        "jp.naver.line.mac",
        "com.alibaba.DingTalkMac",
        "com.microsoft.teams2"
    ]

    private static let codeBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "com.github.wez.wezterm",
        "org.alacritty",
        "com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.apple.dt.Xcode",
        "com.exafunction.windsurf",
        "dev.zed.Zed"
    ]

    private static let documentBundleIDs: Set<String> = [
        "com.apple.mail",
        "com.readdle.smartemail-Mac",
        "com.mimestream.Mimestream",
        "notion.id",
        "com.linear",
        "md.obsidian",
        "net.shinyfrog.bear",
        "com.lukilabs.lukiapp",
        "com.apple.Notes",
        "com.apple.iWork.Pages",
        "com.microsoft.Word"
    ]

    public static func classify(bundleIdentifier: String?) -> AppContextStyle {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return .neutral
        }
        if chatBundleIDs.contains(bundleIdentifier) {
            return .chat
        }
        if codeBundleIDs.contains(bundleIdentifier) || bundleIdentifier.hasPrefix("com.jetbrains.") {
            return .code
        }
        if documentBundleIDs.contains(bundleIdentifier) {
            return .document
        }
        return .neutral
    }
}

public struct ActiveAppContext: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let appName: String?
    public let style: AppContextStyle
    public let selectedText: String?
    public let isEditableFocus: Bool?

    public init(
        bundleIdentifier: String? = nil,
        appName: String? = nil,
        style: AppContextStyle? = nil,
        selectedText: String? = nil,
        isEditableFocus: Bool? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.style = style ?? AppContextStyle.classify(bundleIdentifier: bundleIdentifier)
        self.selectedText = selectedText
        self.isEditableFocus = isEditableFocus
    }
}

public protocol ActiveAppContextProvider: Sendable {
    func captureCurrentContext() async -> ActiveAppContext
}
