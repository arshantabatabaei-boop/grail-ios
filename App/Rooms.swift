import CoreGraphics
import Foundation

/// The backgrounds. Each is worked out pixel by pixel, once per song, and is a still picture after that.
/// The Mac app draws the very same ones with this file. Up is -y, (0, 0) is the middle of the cover, 1 is the picture's short side.
enum Room: String, CaseIterable {
    case liquid, velvet

    typealias V3 = SIMD3<Float>
    typealias V2 = SIMD2<Float>

    static func draw(_ kind: Room, _ cover: CGImage?, w: Int, h: Int, fx: Float = 0.5, fy: Float = 0.36) -> CGImage? {
        let u = Float(min(w, h)), ox = fx * Float(w), oy = fy * Float(h)
        let ink = Ink(cover), low = Float(h) / u * (1 - fy), wide = Float(w) / u
        let tall = h * 2 > w * 3
        var px = [UInt8](repeating: 255, count: w * h * 4)
        px.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let out = b.baseAddress!
            DispatchQueue.concurrentPerform(iterations: (h + 15) / 16) { band in
                for y in band * 16..<min(h, band * 16 + 16) { for x in 0..<w {
                    let p = V2((Float(x) - ox) / u, (Float(y) - oy) / u)
                    var c: V3
                    switch kind {
                    case .liquid: c = liquid(p, ink)
                    case .velvet: c = velvet(p, ink, u)
                    }
                    // Calmer where the words are, darker in the corners.
                    let v = p / V2(max(wide, 1), max(low, 0.7)), edge = 1 - 0.45 * smooth(0.45, 1.25, (v * v).sum().squareRoot())
                    c *= edge * (1 - (tall ? (kind == .liquid ? 0.80 : 0.62) : 0.42) * smooth(0.28, 0.75, p.y))
                    c = tone(c)
                    // A little film grain, which also hides steps in the dark.
                    let g = (rnd(x, y, 1) + rnd(x, y, 2) - 1) * 2.6
                    let i = (y * w + x) * 4
                    for k in 0..<3 { out[i + k] = UInt8(max(0, min(255, c[k] * 255 + g + 0.5))) }
                } }
            }
        }
        guard let pr = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: the cover's colours

    struct Ink {
        static let n = 40
        var map = [V3](repeating: V3(0.16, 0.07, 0.34), count: n * n)
        var tint = V3(0.52, 0.27, 1), second = V3(0.85, 0.3, 0.95)
        init(_ cover: CGImage?) {
            let n = Ink.n
            guard let cover else {
                for y in 0..<n { for x in 0..<n { let a = Room.fbm(Float(x) * 0.09, Float(y) * 0.09, 3, 5), b = Room.fbm(Float(x) * 0.07 + 9, Float(y) * 0.07, 3, 8); map[y * n + x] = Room.mix(V3(0.05, 0.02, 0.16), Room.mix(V3(0.45, 0.16, 1), V3(0.95, 0.25, 0.75), Room.smooth(-0.1, 0.4, b)), Room.smooth(-0.35, 0.45, a)) } }
                return
            }
            var b = [UInt8](repeating: 0, count: n * n * 4)
            b.withUnsafeMutableBytes { p in
                let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                c?.interpolationQuality = .high
                c?.draw(cover, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
            for i in 0..<n * n { let c = V3(Float(b[i * 4]), Float(b[i * 4 + 1]), Float(b[i * 4 + 2])) / 255; map[i] = c * c }
            // The strongest colours, counted by hue.
            var bins = [V3](repeating: .zero, count: 12), weight = [Float](repeating: 0, count: 12)
            for c in map {
                let hi = c.max(), lo = c.min(), d = hi - lo
                guard d > 0.02 else { continue }
                var t = c.x == hi ? (c.y - c.z) / d : c.y == hi ? 2 + (c.z - c.x) / d : 4 + (c.x - c.y) / d
                if t < 0 { t += 6 }
                let k = min(11, Int(t * 2)), s = d * d / max(hi, 0.01)
                bins[k] += c / hi * s; weight[k] += s
            }
            let order = weight.indices.sorted { weight[$0] > weight[$1] }.filter { weight[$0] > 0.4 }
            func pure(_ k: Int) -> V3 { let c = bins[k] / weight[k]; return Room.mix(V3(repeating: c.sum() / 3), c, 1.35).clamped(lowerBound: .zero, upperBound: V3(repeating: 1)) }
            // Always purple first: the cover only leans it one way.
            if let a = order.first { tint = Room.mix(V3(0.5, 0.24, 1), pure(a), 0.25); second = Room.mix(V3(0.8, 0.28, 0.95), pure(order.count > 1 ? order[1] : a), 0.5) }
        }
        func at(_ u: Float, _ v: Float) -> V3 {
            let n = Ink.n, x = max(0, min(Float(n) - 1.001, u * Float(n - 1))), y = max(0, min(Float(n) - 1.001, v * Float(n - 1)))
            let i = Int(x), j = Int(y); var fx = x - Float(i), fy = y - Float(j)
            fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy)
            return Room.mix(Room.mix(map[j * n + i], map[j * n + i + 1], fx), Room.mix(map[(j + 1) * n + i], map[(j + 1) * n + i + 1], fx), fy)
        }
        func soft(_ u: Float, _ v: Float, _ r: Float) -> V3 {
            var s = V3.zero
            for k in 0..<8 { let a = Float(k) * 0.785 + 0.3, q: Float = k % 2 == 0 ? r : r * 0.5; s += at(u + cos(a) * q, v + sin(a) * q) }
            return s / 8
        }
    }

    // MARK: Black oil with a few studio lights over it

    static func liquid(_ p0: V2, _ ink: Ink) -> V3 {
        func height(_ p: V2) -> Float {
            let q = V2(noise(p.x * 0.9, p.y * 0.9, 11), noise(p.x * 0.9 + 4, p.y * 0.9, 12))
            let r = V2(noise(p.x * 1.25 + 2.6 * q.x, p.y * 1.25 + 2.6 * q.y, 13), noise(p.x * 1.25 + 2.6 * q.x + 7, p.y * 1.25 + 2.6 * q.y, 14))
            return noise(p.x * 1.1 + 2.3 * r.x, p.y * 1.1 + 2.3 * r.y, 15) + 0.22 * noise(p.x * 2.6 + 3 * r.y, p.y * 2.6 + 3 * r.x, 16)
        }
        // Poured across at a slant, so the folds run long.
        let p = V2(p0.x * 0.82 + p0.y * 0.5, p0.y * 0.95 - p0.x * 0.42) * V2(0.56, 1.02) + V2(3.1, 1.7), e: Float = 0.004
        let h = height(p), dx = (height(p + V2(e, 0)) - h) / e, dy = (height(p + V2(0, e)) - h) / e
        let n = unit(V3(-dx * 0.72, -dy * 0.72, 1)), r = V3(2 * n.z * n.x, 2 * n.z * n.y, 2 * n.z * n.z - 1)
        let a = r.x * 0.62 + r.y * 0.78, b = r.x * 0.78 - r.y * 0.62
        // A long soft box, a thin bright tube, and a coloured one from the other side.
        let box = smooth(0.34, 0.62, -a) * smooth(1.02, 0.8, -a) * (0.35 + 0.65 * smooth(-0.9, 0.5, b))
        let tube = bump(a + 0.71, 0.028) + 0.4 * bump(a + 0.4, 0.014)
        let side = smooth(0.42, 0.9, a) * smooth(-0.7, 0.4, -b), rim = pow(1 - n.z, 2.2)
        var c = V3(0.0035, 0.002, 0.008)
        c += ink.tint * V3(0.55, 0.42, 0.8) * box * 0.27
        c += mix(ink.tint, V3(1, 0.95, 1), 0.62) * tube * 0.62
        c += mix(ink.second, ink.tint, 0.35) * side * 0.2
        c += ink.tint * V3(0.6, 0.4, 0.9) * rim * 0.034
        return c * (0.55 + 0.45 * smooth(-0.5, 0.35, h))
    }

    // MARK: Heavy velvet in the light of one lamp

    static func velvet(_ p: V2, _ ink: Ink, _ u: Float) -> V3 {
        // Cloth thrown down: long folds that gather, split and roll over each other.
        func height(_ p0: V2) -> Float {
            let p = V2(p0.x * 0.80 - p0.y * 0.60, p0.x * 0.60 + p0.y * 0.80)
            let q = V2(noise(p.x * 0.8, p.y * 0.55, 61), noise(p.x * 0.8 + 5, p.y * 0.55, 62)), x = p.x + 0.55 * q.x + 0.10 * noise(p.x * 2.2, p.y * 1.7, 63), y = p.y + 0.5 * q.y
            let a = noise(x * 2.5, y * 0.55, 64), b = noise(x * 5.6 + 1.6 * a, y * 0.9 + 3, 65), c = noise(x * 11 + 2 * b, y * 1.7, 66)
            // Rounded tops, narrow valleys.
            return 0.33 * (0.6 - (a * a + 0.004).squareRoot()) + 0.105 * (0.6 - (b * b + 0.006).squareRoot()) + 0.018 * c
        }
        let e: Float = 0.003, h = height(p), n = unit(V3(-(height(p + V2(e, 0)) - h) / e, -(height(p + V2(0, e)) - h) / e, 1))
        let lamp = V3(-1.1, -1.5, 1.2), to = unit(lamp - V3(p.x, p.y, 0)), near = 1 / (0.62 + ((p.x + 0.25) * (p.x + 0.25) * 0.42 + (p.y + 0.4) * (p.y + 0.4) * 0.8))
        // Pile stands up from the cloth: brightest at the turn of a fold, almost black face on.
        let diff = max(0, (n * to).sum()), turn = pow(1 - max(0, n.z), 1.35), back = max(0, (n * unit(V3(0.9, 0.35, 0.45))).sum())
        let brushed = 0.72 + 0.62 * fbm(p.x * 2.1 + 3, p.y * 1.3, 4, 67)
        let pile = 0.90 + 0.20 * noise(p.x * u * 0.36, p.y * u * 0.10, 68) + 0.12 * (rnd(Int(p.x * u) + 9000, Int(p.y * u * 0.4) + 9000, 69) - 0.5)
        let deep = smooth(0.12, 0.24, h)
        var c = ink.tint * V3(0.42, 0.22, 0.66) * diff * 0.055
        c += mix(ink.tint, V3(0.92, 0.72, 1), 0.28) * turn * pow(diff, 0.8) * 1.05
        c += ink.second * V3(0.7, 0.5, 0.9) * turn * pow(back, 2) * 0.30
        return V3(0.004, 0.0018, 0.010) + c * near * brushed * pile * (0.16 + 0.84 * deep) * 0.8
    }

    // MARK: small tools

    @inline(__always) static func rnd(_ x: Int, _ y: Int, _ s: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 0x8da6b343 ^ UInt32(truncatingIfNeeded: y) &* 0xd8163841 ^ UInt32(truncatingIfNeeded: s) &* 0xcb1ab31f
        h ^= h >> 15; h = h &* 0x2c1b3c6d; h ^= h >> 12; h = h &* 0x297a2d39; h ^= h >> 15
        return Float(h >> 8) / 16777216
    }
    /// Smooth noise, about -0.7 to 0.7.
    @inline(__always) static func noise(_ x: Float, _ y: Float, _ s: Int) -> Float {
        let xf = floorf(x), yf = floorf(y), i = Int(xf), j = Int(yf), a = x - xf, b = y - yf
        @inline(__always) func g(_ i: Int, _ j: Int, _ x: Float, _ y: Float) -> Float {
            var h = UInt32(truncatingIfNeeded: i) &* 0x8da6b343 ^ UInt32(truncatingIfNeeded: j) &* 0xd8163841 ^ UInt32(truncatingIfNeeded: s) &* 0xcb1ab31f
            h ^= h >> 15; h = h &* 0x2c1b3c6d; h ^= h >> 12
            let u: Float = h & 1 == 0 ? x : -x, v: Float = h & 2 == 0 ? y : -y
            switch (h >> 2) & 3 { case 0: return u + v * 0.41; case 1: return u * 0.41 + v; case 2: return u * 0.92 - v * 0.6; default: return v * 0.92 - u * 0.6 }
        }
        let u = a * a * a * (a * (a * 6 - 15) + 10), v = b * b * b * (b * (b * 6 - 15) + 10)
        let p = g(i, j, a, b), q = g(i + 1, j, a - 1, b), r = g(i, j + 1, a, b - 1), t = g(i + 1, j + 1, a - 1, b - 1)
        return p + (q - p) * u + (r - p) * v + (p - q - r + t) * u * v
    }
    static func fbm(_ x: Float, _ y: Float, _ n: Int, _ s: Int) -> Float { var a: Float = 0.5, f: Float = 1, o: Float = 0; for k in 0..<n { o += a * noise(x * f, y * f, s + k * 97); a *= 0.5; f *= 2.03 }; return o * 1.6 }
    @inline(__always) static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    @inline(__always) static func bump(_ x: Float, _ w: Float) -> Float { exp(-x * x / (w * w)) }
    @inline(__always) static func mix(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
    @inline(__always) static func unit(_ v: V3) -> V3 { v / (v * v).sum().squareRoot() }
    /// Light to screen, with soft highlights.
    @inline(__always) static func tone(_ c: V3) -> V3 {
        let l = (c * V3(0.25, 0.6, 0.15)).sum(), v = mix(V3(repeating: l), c, 1.32).clamped(lowerBound: .zero, upperBound: V3(repeating: 8)) * 1.9
        let y = v * (1 + v * 0.3) / (1 + v), r = V3(y.x.squareRoot(), y.y.squareRoot(), y.z.squareRoot())
        return mix(r * r * (3 - 2 * r), r, 0.38) + V3(0.016, 0.008, 0.030)
    }
}
