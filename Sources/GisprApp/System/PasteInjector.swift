import AppKit
import ApplicationServices
import Foundation
import GisprCore

struct PasteInjector: TextInjectorProtocol {
    func inject(text: String, restoreClipboard: Bool, allowAutoPaste: Bool) async -> InjectionOutcome {
        let trusted = AXIsProcessTrusted()

        let snapshot: [[NSPasteboard.PasteboardType: Data]] = await MainActor.run {
            let pasteboard = NSPasteboard.general
            let saved = snapshotPasteboard(pasteboard)
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return saved
        }

        guard allowAutoPaste else {
            return .copiedToClipboardOnly(
                reason: "No active text field focused. Copied to clipboard."
            )
        }

        guard trusted else {
            return .copiedToClipboardOnly(
                reason: "Copied to clipboard. Grant Accessibility permission for auto-paste."
            )
        }

        let expectedChangeCount = await MainActor.run {
            let count = NSPasteboard.general.changeCount
            postCommandV()
            return count
        }

        if restoreClipboard {
            try? await Task.sleep(for: .milliseconds(350))
            await MainActor.run {
                let pasteboard = NSPasteboard.general
                guard pasteboard.changeCount == expectedChangeCount else { return }
                restorePasteboard(pasteboard, from: snapshot)
            }
        }

        return .pasted
    }

    @MainActor
    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict.isEmpty ? nil : dict
        }
    }

    @MainActor
    private func restorePasteboard(
        _ pasteboard: NSPasteboard,
        from snapshot: [[NSPasteboard.PasteboardType: Data]]
    ) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let items = snapshot.map { entry -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    @MainActor
    private func postCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCodeV: CGKeyCode = 9

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
