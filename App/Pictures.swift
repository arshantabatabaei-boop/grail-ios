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

    /// The backdrop: the cover cut into the grooves of a giant record, purple on black. Drawn once per song.
    static func grooves(_ cover: CGImage?, w: Int = 660, h: Int = 1430) -> CGImage? {
        let side = Int(Double(w) * 2.3), g = cover.map { grey($0, 220, 220) }
        let cx = Double(w) / 2, cy = Double(h) * 0.33, left = cx - Double(side) / 2, top = cy - Double(side) * 0.5
        var sum = 0.0
        if let g { sum = g.reduce(0.0) { $0 + Double($1) } / Double(g.count) / 255 }
        let gain = min(1.5, 0.3 / max(sum, 0.001))
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let ink: [(Double, Double, Double, Double)] = [(0, 7, 4, 12), (0.3, 26, 12, 52), (0.62, 72, 32, 142), (0.86, 134, 82, 226), (1, 196, 164, 250)]
        px.withUnsafeMutableBufferPointer { px in
            for y in 0..<h { for x in 0..<w {
                let dx = Double(x) - cx, dy = Double(y) - cy, r = (dx * dx + dy * dy).squareRoot(), a = atan2(dy, dx)
                var tone = 0.0
                if let g {
                    let u = (Double(x) - left) / Double(side) * 219, v = (Double(y) - top) / Double(side) * 219
                    if u >= 0, v >= 0, u < 219, v < 219 {
                        let i = Int(u), j = Int(v), fu = u - Double(i), fv = v - Double(j)
                        let p = (Double(g[j * 220 + i]) * (1 - fu) + Double(g[j * 220 + i + 1]) * fu) * (1 - fv) + (Double(g[(j + 1) * 220 + i]) * (1 - fu) + Double(g[(j + 1) * 220 + i + 1]) * fu) * fv
                        tone = p / 255 * gain * min(1, (219 - v) / 95)  // melts away, no edge
                    }
                }
                let light = pow(cos(a + 2.25) * 0.5 + 0.5, 22) + 0.7 * pow(cos(a + 0.62) * 0.5 + 0.5, 30)
                let t = min(1, tone * 0.95 + 0.05 + 0.3 * light), pitch = 6.0
                let off = abs((r / pitch).truncatingRemainder(dividingBy: 1) - 0.5) * pitch
                var line = min(1, max(0, pow(t, 0.75) * pitch * 0.47 - off + 0.6))
                if (r / pitch).truncatingRemainder(dividingBy: 44) < 1.6 { line *= 0.2 }
                line *= min(1, max(0.1, 1.15 - Double(y) / Double(h) * 1.25))
                let k = min(1, 0.26 + t * 0.62)
                var c = (7.0, 4.0, 12.0)
                for n in 1..<ink.count where k <= ink[n].0 {
                    let p = ink[n - 1], q = ink[n], f = (k - p.0) / (q.0 - p.0)
                    c = (p.1 + (q.1 - p.1) * f, p.2 + (q.2 - p.2) * f, p.3 + (q.3 - p.3) * f); break
                }
                let i = (y * w + x) * 4
                px[i] = UInt8(7 + (c.0 - 7) * line); px[i + 1] = UInt8(4 + (c.1 - 4) * line); px[i + 2] = UInt8(12 + (c.2 - 12) * line)
            } }
        }
        guard let pr = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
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
