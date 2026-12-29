import AppKit
import ImageIO

struct WallpaperDisplay: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let primary: Bool
    let externalLG: Bool
    var label: String { "\(name) (\(primary ? "Primary" : "Secondary"))" }

    static func resolve(_ screens: [Self], selected: String?, automatic: String?) -> Self? {
        if let uuid = selected ?? automatic { return screens.first { $0.id == uuid } }
        let matches = screens.filter(\.externalLG)
        return matches.count == 1 ? matches.first : nil
    }

    @MainActor static func available() -> [(display: Self, screen: NSScreen)] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
            let id = number.uint32Value
            return (Self(id: CFUUIDCreateString(nil, uuid) as String, name: screen.localizedName,
                         primary: id == CGMainDisplayID(),
                         externalLG: CGDisplayVendorNumber(id) == DisplayInfo.lgVendorID && CGDisplayIsBuiltin(id) == 0),
                    screen)
        }
    }
}

struct WallpaperFile: Equatable, Sendable {
    let url: URL
    let modified: Date?
    let size: Int?

    static func inspect(_ url: URL) async -> Self? {
        await Task.detached(priority: .utility) {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                else { return nil }
            return Self(url: url, modified: values.contentModificationDate, size: values.fileSize)
        }.value
    }
}

enum WallpaperColor {
    @MainActor static func location(selected: String?, automatic: String?) -> URL? {
        let screens = WallpaperDisplay.available()
        guard let match = WallpaperDisplay.resolve(screens.map(\.display), selected: selected, automatic: automatic),
              let screen = screens.first(where: { $0.display.id == match.id })?.screen,
              let url = NSWorkspace.shared.desktopImageURL(for: screen), url.isFileURL else { return nil }
        // Avoid NSURL's cached file properties when macOS replaces a file in place.
        return URL(fileURLWithPath: url.path)
    }

    @MainActor static func sample(profile: DisplayLockProfile, selected: String? = nil) async -> Int? {
        // HDMI can still be attaching immediately after Wake-on-LAN.
        for attempt in 0...12 {
            guard !Task.isCancelled else { return nil }
            if let url = location(selected: selected, automatic: profile.displayUUID) {
                return await read(url)
            }
            if attempt < 12 { try? await Task.sleep(for: .milliseconds(500)) }
        }
        return nil
    }

    // Even a file URL may be on a sleeping volume. Stop waiting independently
    // of ImageIO, which cannot be cancelled once a decode starts.
    static func read(_ url: URL) async -> Int? {
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        DispatchQueue.global(qos: .utility).async {
            defer { continuation.finish() }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 64]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            pixels.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                    bytesPerRow: 256, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            }
            if let rgb = dominant(pixels) { continuation.yield(rgb) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { continuation.finish() }
        for await color in stream { return color }
        return nil
    }

    // Group nearby sRGB shades, then average only the most common bucket.
    static func dominant(_ rgba: [UInt8]) -> Int? {
        var bins = Array(repeating: (count: 0, red: 0, green: 0, blue: 0), count: 512)
        for i in stride(from: 0, to: rgba.count - 3, by: 4) where rgba[i+3] >= 128 {
            let r = Int(rgba[i]), g = Int(rgba[i+1]), b = Int(rgba[i+2])
            let bin = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5)
            bins[bin].count += 1
            bins[bin].red += r
            bins[bin].green += g
            bins[bin].blue += b
        }
        guard let best = bins.max(by: { $0.count < $1.count }), best.count > 0 else { return nil }
        let rgb = (best.red / best.count) << 16 | (best.green / best.count) << 8 | (best.blue / best.count)
        return rgb == 0 ? nil : rgb
    }
}
