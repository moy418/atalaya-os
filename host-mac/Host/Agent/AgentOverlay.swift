import AppKit

/// A colored frame around the workspace display while an agent has control, so anyone looking at
/// the Mac knows it is being driven. Click-through and kept out of screen capture.
final class AgentOverlay {
    private var window: NSWindow?

    func show(on screen: NSScreen?, paused: Bool) {
        guard let screen else { hide(); return }
        let w = window ?? makeWindow()
        w.setFrame(screen.frame, display: true)
        w.contentView?.layer?.borderColor = (paused ? NSColor.systemGray : NSColor.systemOrange).cgColor
        w.orderFrontRegardless()
        window = w
    }

    func hide() {
        window?.orderOut(nil)
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .screenSaver
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.sharingType = .none
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderWidth = 5
        view.layer?.cornerRadius = 10
        w.contentView = view
        return w
    }
}
