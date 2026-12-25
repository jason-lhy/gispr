import AppKit
import CoreGraphics
import IOKit.hidsystem

enum SystemMediaKey {
    static func postPlayPauseKey() async {
        await MainActor.run {
            let keyCode = Int(NX_KEYTYPE_PLAY)
            let events: [(modifierRaw: UInt, data1: Int)] = [
                (0x0A00, (keyCode << 16) | (0x0A << 8)),
                (0x0B00, (keyCode << 16) | (0x0B << 8))
            ]

            for spec in events {
                guard let nsEvent = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: spec.modifierRaw),
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: spec.data1,
                    data2: -1
                ),
                let cgEvent = nsEvent.cgEvent else {
                    continue
                }
                cgEvent.flags = []
                cgEvent.post(tap: .cghidEventTap)
            }
        }
    }
}
