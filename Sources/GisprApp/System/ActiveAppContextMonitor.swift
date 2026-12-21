import AppKit
import ApplicationServices
import Foundation
import GisprCore

final class ActiveAppContextMonitor: ActiveAppContextProvider {
    private static let nonEditableRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuItem",
        "AXMenuBarItem",
        "AXSlider",
        "AXToolbar",
        "AXSplitter"
    ]

    private static let finderEditableRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXSearchField",
        "AXComboBox"
    ]

    func captureCurrentContext() async -> ActiveAppContext {
        await MainActor.run {
            let frontmost = NSWorkspace.shared.frontmostApplication
            let bundleID = frontmost?.bundleIdentifier
            let appName = frontmost?.localizedName

            guard AXIsProcessTrusted() else {
                return ActiveAppContext(
                    bundleIdentifier: bundleID,
                    appName: appName,
                    selectedText: nil,
                    isEditableFocus: nil
                )
            }

            let systemWide = AXUIElementCreateSystemWide()
            var focusedRef: CFTypeRef?
            let focusStatus = AXUIElementCopyAttributeValue(
                systemWide,
                kAXFocusedUIElementAttribute as CFString,
                &focusedRef
            )
            guard focusStatus == .success, let focusedRef else {
                return ActiveAppContext(
                    bundleIdentifier: bundleID,
                    appName: appName,
                    selectedText: nil,
                    isEditableFocus: nil
                )
            }

            let element = focusedRef as! AXUIElement

            var roleRef: CFTypeRef?
            let roleStatus = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
            let role = (roleStatus == .success) ? (roleRef as? String) : nil

            var selectedRef: CFTypeRef?
            let selStatus = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef)
            let selectedText = (selStatus == .success)
                ? (selectedRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                : nil

            let isEditableFocus: Bool?
            if let role, Self.nonEditableRoles.contains(role) {
                isEditableFocus = false
            } else if bundleID == "com.apple.finder" {
                if let role, Self.finderEditableRoles.contains(role) {
                    isEditableFocus = true
                } else {
                    isEditableFocus = false
                }
            } else {
                isEditableFocus = nil
            }

            return ActiveAppContext(
                bundleIdentifier: bundleID,
                appName: appName,
                selectedText: (selectedText?.isEmpty == true) ? nil : selectedText,
                isEditableFocus: isEditableFocus
            )
        }
    }
}
