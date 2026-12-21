import AppKit

enum MenuBarIcon {
    static let idleTemplate: NSImage = {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let pillRect = NSRect(x: 1.5, y: 3.5, width: 19, height: 11)
            let pill = NSBezierPath(roundedRect: pillRect, xRadius: 5.5, yRadius: 5.5)
            pill.lineWidth = 1.4
            pill.stroke()

            let dot = NSBezierPath(ovalIn: NSRect(x: 4.6, y: 7.4, width: 3.2, height: 3.2))
            dot.fill()

            let bar1 = NSBezierPath(roundedRect: NSRect(x: 9.7, y: 7.2, width: 1.7, height: 3.6), xRadius: 0.85, yRadius: 0.85)
            let bar2 = NSBezierPath(roundedRect: NSRect(x: 12.7, y: 5.7, width: 1.7, height: 6.6), xRadius: 0.85, yRadius: 0.85)
            let bar3 = NSBezierPath(roundedRect: NSRect(x: 15.7, y: 6.7, width: 1.7, height: 4.6), xRadius: 0.85, yRadius: 0.85)
            bar1.fill()
            bar2.fill()
            bar3.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
