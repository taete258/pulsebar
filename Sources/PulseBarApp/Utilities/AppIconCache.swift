import AppKit
import PulseBarCore

/// Ultra-low-RAM process icon cache: downsamples 1024x1024 app icons (~4 MB each)
/// into 32x32 px (@2x 16x16 pt, ~4 KB each) bitmaps and purges completely when UI closes.
@MainActor
public final class AppIconCache {
    public static let shared = AppIconCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 40
        c.totalCostLimit = 256 * 1024 // Strictly capped at 256 KB
        return c
    }()

    private lazy var fallbackDaemonIcon: NSImage = {
        let img = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 16, height: 16))
        return img
    }()

    private init() {}

    public func purgeAll() {
        cache.removeAllObjects()
    }

    public func icon(for entry: ProcessEntry) -> NSImage {
        let cacheKey = (entry.bundlePath ?? (entry.executablePath.isEmpty ? "pid:\(entry.pid)" : entry.executablePath)) as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let small: NSImage? = autoreleasepool {
            var sourceImage: NSImage?
            if let running = NSRunningApplication(processIdentifier: entry.pid), let ic = running.icon {
                sourceImage = ic
            } else if let bundlePath = entry.bundlePath, FileManager.default.fileExists(atPath: bundlePath) {
                sourceImage = NSWorkspace.shared.icon(forFile: bundlePath)
            } else if !entry.executablePath.isEmpty, entry.executablePath.hasPrefix("/Applications/") {
                sourceImage = NSWorkspace.shared.icon(forFile: entry.executablePath)
            }
            guard let raw = sourceImage else { return nil }
            return Self.downsample(raw, pointSize: 16, scale: 2)
        }
        guard let small else {
            return fallbackDaemonIcon
        }
        cache.setObject(small, forKey: cacheKey, cost: 4096)
        return small
    }

    public func icon(forBundlePath bundlePath: String?) -> NSImage? {
        guard let bundlePath, FileManager.default.fileExists(atPath: bundlePath) else {
            return nil
        }
        let cacheKey = "bundle:\(bundlePath)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        let small: NSImage = autoreleasepool {
            let raw = NSWorkspace.shared.icon(forFile: bundlePath)
            return Self.downsample(raw, pointSize: 24, scale: 2)
        }
        cache.setObject(small, forKey: cacheKey, cost: 9216)
        return small
    }

    private static func downsample(_ image: NSImage, pointSize: CGFloat, scale: CGFloat) -> NSImage {
        let pixelDim = Int(pointSize * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDim,
            pixelsHigh: pixelDim,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return image
        }
        rep.size = NSSize(width: pointSize, height: pointSize)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            ctx.imageInterpolation = .high
            NSGraphicsContext.current = ctx
            image.draw(
                in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: pointSize, height: pointSize))
        out.addRepresentation(rep)
        return out
    }
}
