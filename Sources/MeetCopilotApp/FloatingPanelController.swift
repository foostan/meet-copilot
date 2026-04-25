import AppKit
import SwiftUI

/// Borderless, always-on-top, all-Spaces floating panel that hosts the
/// real-time overlay content. The panel does NOT take key focus
/// (`becomesKey == false`) so the user can keep interacting with their
/// meeting app underneath.
final class FloatingPanel: NSPanel {
    init<Content: View>(content: () -> Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.borderless, .nonactivatingPanel, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        self.isMovableByWindowBackground = true
        self.hasShadow = true
        self.backgroundColor = .clear
        self.isOpaque = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.hidesOnDeactivate = false

        let host = NSHostingController(rootView: AnyView(content()))
        self.contentViewController = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPanelController {
    private var panel: FloatingPanel?

    func show(state: AppState) {
        if panel == nil {
            let view = OverlayView(state: state)
            panel = FloatingPanel { view }
            // Place top-right of the main display.
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                let size = NSSize(width: 420, height: 360)
                let origin = NSPoint(
                    x: frame.maxX - size.width - 24,
                    y: frame.maxY - size.height - 24
                )
                panel?.setFrame(NSRect(origin: origin, size: size), display: true)
            }
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func toggle(state: AppState) {
        if let panel = panel, panel.isVisible {
            hide()
        } else {
            show(state: state)
        }
    }
}
