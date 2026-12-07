import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Straight (not premultiplied) 8-bit RGBA pixels.
public struct RGBABitmap {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init?(_ image: CGImage) {
        let width = image.width, height = image.height
        self.width = width
        self.height = height
        guard width > 0, height > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        // Un-premultiply.
        var i = 0
        while i < buffer.count {
            let a = Int(buffer[i + 3])
            if a > 0 && a < 255 {
                buffer[i] = UInt8(min(255, Int(buffer[i]) * 255 / a))
                buffer[i + 1] = UInt8(min(255, Int(buffer[i + 1]) * 255 / a))
                buffer[i + 2] = UInt8(min(255, Int(buffer[i + 2]) * 255 / a))
            }
            i += 4
        }
        pixels = buffer
    }

    /// Smallest rectangle (top-left origin) holding every pixel with alpha above `threshold`.
    public func opaqueBounds(threshold: UInt8 = 0) -> (x: Int, y: Int, width: Int, height: Int)? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width where pixels[row + x * 4 + 3] > threshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return (minX, minY, maxX - minX + 1, maxY - minY + 1)
    }
}

public enum LogoTone: String, Sendable {
    /// Dark artwork: reads on a light card.
    case dark
    /// Light artwork: reads on a dark card.
    case light
    /// Coloured, or has its own solid background: usable on either.
    case neutral
}

public enum ImageTools {
    public static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    public static func jpegData(_ image: CGImage, quality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Redraws an image at an exact pixel size, keeping transparency.
    public static func resized(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Scales down so the longest side is at most `maxSide`. Never scales up.
    public static func fitted(_ image: CGImage, maxSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let scale = Double(maxSide) / Double(longest)
        return resized(image, width: max(1, Int(Double(image.width) * scale)),
                       height: max(1, Int(Double(image.height) * scale))) ?? image
    }

    /// Crops away fully transparent margins.
    public static func trimmed(_ image: CGImage) -> CGImage {
        guard let bitmap = RGBABitmap(image), let b = bitmap.opaqueBounds(threshold: 4) else { return image }
        if b.width == image.width && b.height == image.height { return image }
        return image.cropping(to: CGRect(x: b.x, y: b.y, width: b.width, height: b.height)) ?? image
    }

    /// Draws SVG markup to a flat bitmap. Nothing in the SVG can run or load.
    public static func rasteriseSVG(_ data: Data, maxSide: Int = 1600) -> CGImage? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = Double(maxSide) / Double(max(image.size.width, image.size.height))
        let w = max(1, Int(image.size.width * scale)), h = max(1, Int(image.size.height * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    /// Whether a logo is dark artwork, light artwork, or neither.
    public static func tone(of image: CGImage) -> LogoTone {
        let small = fitted(image, maxSide: 200)
        guard let bitmap = RGBABitmap(small) else { return .neutral }
        var count = 0.0, transparent = 0.0, lumSum = 0.0, chromaSum = 0.0
        var i = 0
        while i < bitmap.pixels.count {
            let a = Double(bitmap.pixels[i + 3]) / 255
            if a < 0.5 { transparent += 1 } else {
                let r = Double(bitmap.pixels[i]) / 255, g = Double(bitmap.pixels[i + 1]) / 255, b = Double(bitmap.pixels[i + 2]) / 255
                lumSum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                chromaSum += max(r, g, b) - min(r, g, b)
                count += 1
            }
            i += 4
        }
        let total = count + transparent
        guard count > 0, total > 0 else { return .neutral }
        // No transparency at all means the logo carries its own background.
        if transparent / total < 0.02 { return .neutral }
        if chromaSum / count > 0.25 { return .neutral }
        let lum = lumSum / count
        if lum > 0.72 { return .light }
        if lum < 0.35 { return .dark }
        return .neutral
    }

    /// Repaints single-colour artwork in another colour, keeping its shape and soft edges.
    public static func recoloured(_ png: Data, red: UInt8, green: UInt8, blue: UInt8) -> Data? {
        guard let image = cgImage(from: png), var bitmap = RGBABitmap(image) else { return nil }
        var i = 0
        while i < bitmap.pixels.count {
            // Premultiplied output: colour scaled by the pixel's own alpha.
            let a = Int(bitmap.pixels[i + 3])
            bitmap.pixels[i] = UInt8(Int(red) * a / 255)
            bitmap.pixels[i + 1] = UInt8(Int(green) * a / 255)
            bitmap.pixels[i + 2] = UInt8(Int(blue) * a / 255)
            i += 4
        }
        let data = Data(bitmap.pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let out = CGImage(width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: bitmap.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return pngData(out)
    }

    public static func dataURI(_ data: Data, mime: String) -> String {
        "data:\(mime);base64,\(data.base64EncodedString())"
    }

    /// Sniffs the real type from the bytes, ignoring any file name or header.
    public static func sniffType(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(16))
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "image/png" }
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "image/jpeg" }
        if b.count >= 6, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return "image/gif" }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return "image/webp" }
        if b.count >= 4, b[0] == 0, b[1] == 0, b[2] == 1, b[3] == 0 { return "image/x-icon" }
        if b.count >= 12, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return "image/avif" }
        if let head = String(data: data.prefix(1024), encoding: .utf8)?.lowercased(),
           head.contains("<svg") { return "image/svg+xml" }
        return nil
    }
}
