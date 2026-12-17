import AppKit
import SwiftUI

/// Non-intrusive floating HUD panel that shows the 6-digit pairing code even when Do Not Disturb
/// suppresses UNUserNotificationCenter banners. Closes automatically when pairing finishes.
final class PairingWindow {
    private var panel: NSPanel?

    func show(code: String, deviceName: String) {
        let content = PairingHUDView(code: code, deviceName: deviceName) { [weak self] in
            self?.hide()
        }
        let hosting = NSHostingController(rootView: content)
        let size = NSSize(width: 320, height: 136)

        let p = panel ?? makePanel(size: size)
        p.contentViewController = hosting
        p.setContentSize(size)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let origin = NSPoint(x: vf.maxX - size.width - 20, y: vf.maxY - size.height - 20)
            p.setFrameOrigin(origin)
        }
        p.orderFrontRegardless()
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel(size: NSSize) -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        return p
    }
}

private struct PairingHUDView: View {
    let code: String
    let deviceName: String
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VisualEffectHUD()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    Text("Pair \(deviceName)")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                }
                Text("\(code.prefix(3)) \(code.suffix(3))")
                    .font(.system(size: 36, weight: .bold, design: .monospaced))
                    .foregroundStyle(.primary)
                Text("Enter this code on the device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(10)
            .help("Hide pairing code window")
        }
        .frame(width: 320, height: 136)
    }
}

private struct VisualEffectHUD: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
