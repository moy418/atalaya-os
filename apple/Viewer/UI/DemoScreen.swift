import SwiftUI

/// Demo mode: a sample computer screen drawn on the device, so anyone (and App Review) can try the touch
/// controls without installing a host. Nothing here connects to the network.
struct DemoScreen: View {
    let onClose: () -> Void
    @State private var cursor = CGPoint(x: 0.5, y: 0.5)
    @State private var lastAction = "Tap anywhere to click. Drag to move the pointer."
    @State private var openWindow: String? = "Welcome"
    @State private var showAgentInfo = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.45), Color(red: 0.45, green: 0.32, blue: 0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()

                menuBar
                desktopIcons.padding(.top, 48).padding(.leading, 20)
                if let openWindow { window(openWindow, in: geo.size) }

                Image(systemName: "cursorarrow")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .position(x: cursor.x * geo.size.width, y: cursor.y * geo.size.height)
                    .allowsHitTesting(false)

                VStack {
                    Spacer()
                    bottomBar
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    cursor = CGPoint(x: min(max(v.location.x / geo.size.width, 0), 1),
                                     y: min(max(v.location.y / geo.size.height, 0), 1))
                }
                .onEnded { v in
                    lastAction = abs(v.translation.width) + abs(v.translation.height) < 6
                        ? "Click at \(Int(cursor.x * 100))%, \(Int(cursor.y * 100))% of the screen"
                        : "Moved the pointer"
                })
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showAgentInfo) { agentInfo }
    }

    private var menuBar: some View {
        HStack(spacing: 16) {
            Image(systemName: "light.beacon.max.fill")
            Text("Demo Computer").fontWeight(.semibold)
            Text("File"); Text("Edit"); Text("View")
            Spacer()
            Chip(text: "DEMO", color: .orange)
            Text(Date.now, style: .time)
        }
        .font(.footnote)
        .foregroundStyle(.white)
        .padding(.horizontal, 14).frame(height: 30)
        .background(.black.opacity(0.35))
    }

    private var desktopIcons: some View {
        VStack(alignment: .leading, spacing: 18) {
            icon("doc.text", "Notes") { openWindow = "Notes" }
            icon("folder", "Files") { openWindow = "Files" }
            icon("terminal", "Terminal") { openWindow = "Terminal" }
        }
    }

    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: { action(); lastAction = "Opened \(name)" }) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 30)).frame(width: 56, height: 56)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(name).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func window(_ title: String, in size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { openWindow = nil; lastAction = "Closed \(title)" } label: {
                    Circle().fill(.red).frame(width: 12, height: 12)
                }
                .buttonStyle(.plain)
                Circle().fill(.yellow).frame(width: 12, height: 12)
                Circle().fill(.green).frame(width: 12, height: 12)
                Text(title).font(.footnote.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .padding(10)
            .background(.white.opacity(0.12))
            Text(text(for: title))
                .font(title == "Terminal" ? .system(.footnote, design: .monospaced) : .body)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .frame(width: min(size.width * 0.7, 560), height: min(size.height * 0.5, 340))
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .position(x: size.width * 0.55, y: size.height * 0.45)
    }

    private func text(for title: String) -> String {
        switch title {
        case "Welcome":
            return "This is a demo screen drawn on your device.\n\nWith a real computer you see its screen here, live and encrypted end to end, and control it with touch, a keyboard or a mouse.\n\nInstall the free Atalaya host on a Mac, Linux or Windows computer to connect."
        case "Terminal":
            return "$ echo \"hello from Atalaya\"\nhello from Atalaya\n$ _"
        case "Files":
            return "Documents\nDownloads\nPictures"
        default:
            return "Tap the red dot to close this window."
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Text(lastAction).font(.footnote).lineLimit(2)
            Spacer()
            Button { showAgentInfo = true } label: { Label("AI agents", systemImage: "sparkles") }
                .buttonStyle(CardButtonStyle())
            Button("Close demo", action: onClose).buttonStyle(CardButtonStyle(prominent: true))
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(16)
    }

    private var agentInfo: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("AI agents always ask first").font(.title2.weight(.bold))
                    Text("The Atalaya host for Mac can let an AI agent (any MCP client, such as Claude Code) use the computer while you watch from this device.")
                    Text("• The agent only works after you tap Allow on this device.\n• Touch the screen at any time to pause it and take control back.\n• Password apps and the Terminal need an extra yes.\n• Every action the agent takes is logged on the computer.\n• The agent server only listens on the computer itself (localhost) and needs a token created on first launch.")
                    Text("Nothing goes through our servers: there are none. Your devices talk to each other directly, encrypted end to end.")
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAgentInfo = false } } }
        }
    }
}
