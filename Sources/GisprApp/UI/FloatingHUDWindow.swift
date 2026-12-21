import AppKit
import GisprCore
import Observation
import SwiftUI

private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingHUDController {
    private let controller: DictationSessionController
    private var panel: FloatingHUDPanel?
    private var hostingView: NSHostingView<FloatingHUDView>?

    init(controller: DictationSessionController) {
        self.controller = controller
        observeState()
    }

    private func observeState() {
        withObservationTracking {
            _ = controller.state
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncVisibility()
                self.observeState()
            }
        }
        syncVisibility()
    }

    private func syncVisibility() {
        if case .idle = controller.state {
            panel?.orderOut(nil)
            return
        }

        let panel = ensurePanel()
        guard let hostingView else { return }
        hostingView.rootView = FloatingHUDView(controller: controller)
        let fittingSize = hostingView.fittingSize
        let size = NSSize(width: max(120, fittingSize.width), height: max(48, fittingSize.height))

        let targetScreen = screenContainingPointer() ?? NSScreen.main
        if let frame = targetScreen?.visibleFrame {
            let originX = frame.midX - size.width / 2
            let originY = frame.minY + 64
            panel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
        } else {
            panel.setContentSize(size)
        }

        panel.orderFrontRegardless()
    }

    private func ensurePanel() -> FloatingHUDPanel {
        if let panel {
            return panel
        }

        let panel = FloatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let hostingView = NSHostingView(rootView: FloatingHUDView(controller: controller))
        hostingView.sizingOptions = .intrinsicContentSize
        panel.contentView = hostingView

        self.panel = panel
        self.hostingView = hostingView
        return panel
    }

    private func screenContainingPointer() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) }
    }
}
