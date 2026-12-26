import AppKit
import HypathiaCore
import ScreenCaptureKit

/// Takes still pictures of one window the person picked. Nothing is written to disk.
struct WindowCapture {
    struct Choice: Encodable { var id: UInt32, name: String }
    struct Shot: Sendable { var jpeg: Data, spots: [UInt8] }

    /// Longest side sent to Claude; larger pictures cost more without reading better.
    private static let longSide = 1568.0

    private static func windows() async throws -> [SCWindow] {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows.filter {
            $0.windowLayer == 0 && $0.frame.width >= 300 && $0.frame.height >= 200
                && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
        }
    }

    /// Zoom first, then the rest by name.
    static func choices() async -> [Choice] {
        guard CGPreflightScreenCaptureAccess(), let all = try? await windows() else { return [] }
        let zoom = "us.zoom.xos"
        return all.sorted {
            let a = $0.owningApplication?.bundleIdentifier == zoom, b = $1.owningApplication?.bundleIdentifier == zoom
            return a != b ? a : ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "")
        }.map {
            let app = $0.owningApplication?.applicationName ?? "Window", title = $0.title ?? ""
            return Choice(id: $0.windowID, name: title.isEmpty ? app : "\(app): \(title.prefix(60))")
        }
    }

    /// Nil when the window is closed, hidden or can't be read.
    static func shot(of id: UInt32) async -> Shot? {
        guard let window = try? await windows().first(where: { $0.windowID == id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let w = Double(filter.contentRect.width) * Double(filter.pointPixelScale)
        let h = Double(filter.contentRect.height) * Double(filter.pointPixelScale)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, longSide / max(w, h))
        config.width = max(1, Int(w * scale))
        config.height = max(1, Int(h * scale))
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              let spots = spots(image),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        else { return nil }
        return Shot(jpeg: jpeg, spots: spots)
    }

    private static func spots(_ image: CGImage) -> [UInt8]? {
        let w = ScreenWatch.width, h = ScreenWatch.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { return nil }
        return Array(UnsafeRawBufferPointer(start: data, count: w * h))
    }
}
