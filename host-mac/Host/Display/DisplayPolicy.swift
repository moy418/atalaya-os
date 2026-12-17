import Foundation
import CoreGraphics

/// Pure display geometry, scaling, and mirror display selection helpers matching the Linux host.
enum DisplayPolicy {
    static let tvDefaultScale = 1.75
    static let minDisplayScale = 1.0
    static let maxDisplayScale = 2.0

    /// Validates and clamps a live `DISPLAY_SCALE` request into 1.0...2.0.
    static func clampDisplayScale(_ scale: Double) -> Double? {
        guard scale.isFinite, scale > 0 else { return nil }
        return min(max(scale, minDisplayScale), maxDisplayScale)
    }

    /// Computes the effective workspace display scale for a viewer:
    /// explicit override (1.0...2.0) > TV default (1.75) > viewer density (1.0...3.0).
    static func effectiveWorkspaceScale(viewerKind: String, viewerDensity: Double, scaleOverride: Double?) -> Double {
        if let scaleOverride {
            return min(max(scaleOverride, minDisplayScale), maxDisplayScale)
        }
        if viewerKind == "tv" {
            return tvDefaultScale
        }
        return min(max(viewerDensity, 1.0), 3.0)
    }

    /// Largest even dimensions with the source's aspect ratio that fit inside `maxW x maxH` (never upscales).
    /// Matches `fit_size()` in `ref/python-host/atalaya_host/backends/base.py`.
    static func fitSize(srcW: Int, srcH: Int, maxW: Int, maxH: Int, limit: Int = 4096) -> (width: Int, height: Int) {
        guard srcW > 0, srcH > 0 else { return (1920, 1080) }
        let clampedW = max(64, min(maxW, limit))
        let clampedH = max(64, min(maxH, limit))
        let scale = min(Double(clampedW) / Double(srcW), Double(clampedH) / Double(srcH), 1.0)
        let w = Int((Double(srcW) * scale).rounded()) & ~1
        let h = Int((Double(srcH) * scale).rounded()) & ~1
        return (max(w, 64), max(h, 64))
    }

    /// Computes even logical point dimensions for a virtual workspace display at `scale`.
    static func workspacePointSize(streamWidth: Int, streamHeight: Int, scale: Double) -> (width: Int, height: Int) {
        let s = max(1.0, scale)
        let w = max(320, Int((Double(streamWidth) / s).rounded()) & ~1)
        let h = max(240, Int((Double(streamHeight) / s).rounded()) & ~1)
        return (w, h)
    }

    /// Physical pixel resolution of `displayID` (using CGDisplayMode, falling back to CGDisplayPixels*).
    static func displayPixelSize(for displayID: CGDirectDisplayID) -> (width: Int, height: Int) {
        if let mode = CGDisplayCopyDisplayMode(displayID) {
            let w = mode.pixelWidth
            let h = mode.pixelHeight
            if w > 0, h > 0 { return (w, h) }
        }
        return (CGDisplayPixelsWide(displayID), CGDisplayPixelsHigh(displayID))
    }

    /// Picks the best physical display to mirror (for `desktop` viewers), excluding Atalaya virtual displays.
    static func mirrorDisplayID(excluding excluded: Set<CGDirectDisplayID>) -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var list = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &list, &count) == .success else { return nil }

        let candidates = list.prefix(Int(count)).filter { $0 != 0 && !excluded.contains($0) }
        guard !candidates.isEmpty else { return nil }

        let mainID = CGMainDisplayID()
        if candidates.contains(mainID) {
            return mainID
        }
        if let atOrigin = candidates.first(where: {
            let b = CGDisplayBounds($0)
            return abs(b.origin.x) < 1 && abs(b.origin.y) < 1
        }) {
            return atOrigin
        }
        return candidates.max { a, b in
            let sa = displayPixelSize(for: a)
            let sb = displayPixelSize(for: b)
            return (sa.width * sa.height) < (sb.width * sb.height)
        }
    }
}
