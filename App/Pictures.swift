import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum Pic {
    static func load(_ d: Data, max: Int = 2400) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max] as CFDictionary)
    }
    static func jpeg(_ im: CGImage, _ q: Double = 0.92) -> Data {
        let d = NSMutableData()
        guard let o = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(o, im, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        CGImageDestinationFinalize(o)
        return d as Data
    }
    static func grey(_ im: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: w * h)
        b.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            c?.interpolationQuality = .medium
            c?.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return b
    }
    static func crop(_ im: CGImage, _ c: Cut) -> Data {
        let w = Double(im.width), h = Double(im.height), s = min(max(1, (c.side * w).rounded()), w, h)
        let x = min(max(0, (c.x * w).rounded()), w - s), y = min(max(0, (c.y * h).rounded()), h - s)
        guard let o = im.cropping(to: CGRect(x: x, y: y, width: s, height: s)) else { return jpeg(im) }
        return jpeg(s > 1400 ? load(jpeg(o, 0.97), max: 1400) ?? o : o)
    }
    /// Cut off black bars baked into a thumbnail, when both sides have them.
    static func unbar(_ im: CGImage) -> CGImage {
        let W = 160, H = 90, p = grey(im, W, H)
        let col = (0..<W).map { x in (0..<H).allSatisfy { p[$0 * W + x] < 26 } }, row = (0..<H).map { y in (0..<W).allSatisfy { p[y * W + $0] < 26 } }
        func ends(_ f: [Bool]) -> (Double, Double) {
            let a = f.firstIndex(of: false) ?? 0, b = f.reversed().firstIndex(of: false)?.base ?? 0, z = f.count - b, n = Double(f.count)
            let even = a > 0 && z > 0 && Double(abs(a - z)) <= n * 0.03 && Double(a + z) < n * 0.6
            return even ? ((Double(a) + 0.6) / n, 1 - (Double(z) + 0.6) / n) : (0, 1)
        }
        let (l, r) = ends(col), (t, b) = ends(row), w = Double(im.width), h = Double(im.height)
        return im.cropping(to: CGRect(x: l * w, y: t * h, width: (r - l) * w, height: (b - t) * h)) ?? im
    }
    /// The best square of any picture, and the whole picture so it can be moved later.
    static func cover(_ d: Data) -> (whole: Data, square: Data)? {
        guard let raw = load(d) else { return nil }
        let im = unbar(raw), w = Double(im.width), h = Double(im.height)
        let cut = abs(w - h) < max(w, h) * 0.02 ? Cut(x: 0, y: 0, side: min(w, h) / w) : Square.spots(Square.look(load(jpeg(im), max: 1000) ?? im), w, h)[0].cut
        return (jpeg(im, 0.94), crop(im, cut))
    }
}

/// Pictures decoded off the main thread at the size they are shown, so lists scroll at full speed.
final class PicCache: @unchecked Sendable {
    static let shared = PicCache()
    private let c: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 60 << 20; return c }()
    func hit(_ url: URL, _ px: Int) -> CGImage? { c.object(forKey: "\(url.absoluteString)|\(px)" as NSString) }
    func get(_ url: URL, _ px: Int) async -> CGImage? {
        if let h = hit(url, px) { return h }
        let im: CGImage? = await Task.detached(priority: .userInitiated) {
            let d = url.isFileURL ? try? Data(contentsOf: url) : try? await Net.data(url)
            return d.flatMap { Pic.load($0, max: px) }
        }.value
        if let im { c.setObject(im, forKey: "\(url.absoluteString)|\(px)" as NSString, cost: im.bytesPerRow * im.height) }
        return im
    }
}

struct Picture: View {
    let url: URL?
    var px = 200
    @State private var im: CGImage?
    @State private var of: URL?
    var body: some View {
        let now = url.flatMap { PicCache.shared.hit($0, px) } ?? (of == url ? im : nil)
        Color(.tertiarySystemFill)
            .overlay {
                if let now { Image(decorative: now, scale: 1).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.system(size: 18)).foregroundStyle(.tertiary) }
            }
            .clipped()
            .task(id: url) { guard let url else { im = nil; return }; let i = await PicCache.shared.get(url, px); if !Task.isCancelled { im = i; of = url } }
    }
}
struct Cover: View {
    let url: URL?
    var size: CGFloat? = nil
    var radius: CGFloat = 8
    var px = 200
    var body: some View {
        Picture(url: url, px: px).aspectRatio(1, contentMode: .fit).frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}
