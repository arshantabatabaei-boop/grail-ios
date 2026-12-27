import CoreGraphics
import Foundation
import Vision

/// Where the square cover sits on a bigger picture: x and side as shares of the width, y as a share of the height.
struct Cut: Equatable, Codable { var x: Double; var y: Double; var side: Double }

/// On the person or on the title, whole, never on half of each. The same rules as square.py on the Mac.
enum Square {
    struct Seen { var faces: [[Double]] = [], people: [[Double]] = [], text: [[Double]] = [], cols: [Double] = [1], rows: [Double] = [1] }
    typealias Box = (l: Double, t: Double, r: Double, b: Double, worth: Double)

    static func look(_ im: CGImage) -> Seen {
        let faces = VNDetectFaceRectanglesRequest(), text = VNRecognizeTextRequest(), eye = VNGenerateAttentionBasedSaliencyImageRequest(), people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = true
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        let h = VNImageRequestHandler(cgImage: im)
        for r in [faces, people, text, eye] as [VNRequest] { try? h.perform([r]) }
        func box(_ b: CGRect) -> [Double] { [b.minX, 1 - b.maxY, b.width, b.height].map { Double($0) } }
        var s = Seen()
        s.faces = (faces.results ?? []).filter { $0.confidence > 0.4 }.map { box($0.boundingBox) }
        s.people = (people.results ?? []).filter { $0.confidence > 0.5 }.map { box($0.boundingBox) }
        s.text = (text.results ?? []).filter { t in
            let w = t.topCandidates(1).first?.string ?? ""
            return t.confidence >= 0.3 && w.count > 2 && !w.lowercased().contains("vevo")
        }.map { box($0.boundingBox) }
        if let m = eye.results?.first?.pixelBuffer {
            CVPixelBufferLockBaseAddress(m, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(m, .readOnly) }
            let w = CVPixelBufferGetWidth(m), n = CVPixelBufferGetHeight(m), row = CVPixelBufferGetBytesPerRow(m)
            s.cols = .init(repeating: 0, count: w); s.rows = .init(repeating: 0, count: n)
            if let p = CVPixelBufferGetBaseAddress(m) {
                for y in 0..<n { let r = (p + y * row).assumingMemoryBound(to: Float32.self); for x in 0..<w { s.cols[x] += Double(r[x]); s.rows[y] += Double(r[x]) } }
            }
        }
        return s
    }

    static func spots(_ seen: Seen, _ w: Double, _ h: Double) -> [(name: String, cut: Cut)] {
        let m = min(w, h), W = w / m, H = h / m
        var heads = seen.faces.map { [$0[0] * W, $0[1] * H, $0[2] * W, $0[3] * H] }
        for p in seen.people where !seen.faces.contains(where: { f in p[0] <= f[0] + f[2] / 2 && f[0] + f[2] / 2 <= p[0] + p[2] && p[1] <= f[1] + f[3] / 2 && f[1] + f[3] / 2 <= p[1] + p[3] }) {
            let s = min(p[2] * W * 0.5, p[3] * H * 0.5)  // no face found, but the body gives the head away
            heads.append([p[0] * W + (p[2] * W - s) / 2, p[1] * H, s, s])
        }
        let top = heads.map { $0[2] * $0[3] }.max() ?? 0
        let people: [Box] = heads.filter { $0[2] * $0[3] >= top * 0.12 }.map { b in
            (max(0, b[0] - b[2] * 0.12), max(0, b[1] - b[3] * 0.4), min(W, b[0] + b[2] * 1.12), min(H, b[1] + b[3] * 1.15), 1.2 + 1.8 * (b[2] * b[3] / top).squareRoot())
        }
        var blocks: [[Double]] = []
        for t in seen.text.map({ [$0[0] * W, $0[1] * H, $0[2] * W, $0[3] * H] }).sorted(by: { $0[1] < $1[1] }) where t[2] * t[3] >= 0.003 * W * H {
            var n = [t[0], t[1], t[0] + t[2], t[1] + t[3], t[3]]
            while let i = blocks.firstIndex(where: { o in
                n[0] < o[2] + o[4] && o[0] < n[2] + n[4] && n[1] < o[3] + 0.9 * max(o[4], n[4]) && o[1] < n[3] + 0.9 * max(o[4], n[4])
            }) { let o = blocks.remove(at: i); n = [min(n[0], o[0]), min(n[1], o[1]), max(n[2], o[2]), max(n[3], o[3]), max(n[4], o[4])] }
            blocks.append(n)
        }
        let titles: [Box] = blocks.compactMap { b in
            let area = (b[2] - b[0]) * (b[3] - b[1]) / (W * H)
            return area > 0.012 ? (max(0, b[0] - 0.015), max(0, b[1] - 0.015), min(W, b[2] + 0.015), min(H, b[3] + 0.015), min(1.6, 0.4 + 7 * area)) : nil
        }.sorted { $0.worth > $1.worth }

        func place(_ want: [Box], _ avoid: [Box], _ sizes: [Double], _ calm: Double) -> Cut {
            let tc = max(seen.cols.reduce(0, +), 1e-9), tr = max(seen.rows.reduce(0, +), 1e-9)
            func share(_ v: [Double], _ t: Double, _ a: Double, _ z: Double) -> Double {
                var q = 0.0
                for (i, x) in v.enumerated() { let c = (Double(i) + 0.5) / Double(v.count); if a <= c, c <= z { q += x } }
                return q / t
            }
            var best = (0.0, 0.0, 1.0), score = -1e9
            for s in sizes {
                let nx = max(1, Int(((W - s) * 26).rounded())), ny = max(1, Int(((H - s) * 26).rounded()))
                let xs = (0...nx).map { (W - s) * Double($0) / Double(nx) }, ys = (0...ny).map { (H - s) * Double($0) / Double(ny) }
                let ex = xs.map { share(seen.cols, tc, $0 / W, ($0 + s) / W) }, ey = ys.map { share(seen.rows, tr, $0 / H, ($0 + s) / H) }
                for (i, x) in xs.enumerated() { for (j, y) in ys.enumerated() {
                    var pts = 0.6 * (ex[i] + ey[j]) - 0.8 * (1 - s) - calm * (abs(x + s / 2 - W / 2) / W + 0.5 * abs(y + s / 2 - H / 2) / H)
                    for (group, wanted) in [(want, true), (avoid, false)] { for b in group {
                        let k = max(0, min(b.r, x + s) - max(b.l, x)) * max(0, min(b.b, y + s) - max(b.t, y)) / max((b.r - b.l) * (b.b - b.t), 1e-9)
                        if k > 0.975 { if wanted { pts += b.worth * (1 - 0.22 * abs((b.l + b.r) / 2 - (x + s / 2)) / s) } }
                        else if k > 0.004 { pts -= b.worth * (0.45 + 2 * k * (1 - k) - (wanted ? 0.3 * k : 0)) }  // sliced through is ugly
                    } }
                    if pts > score { score = pts; best = (x, y, s) }
                } }
            }
            return Cut(x: best.0 / W, y: best.1 / H, side: best.2 / W)
        }
        let sizes = [1, 0.92, 0.84, 0.76, 0.68, 0.6]
        let both = people + (people.isEmpty ? titles.map { ($0.l, $0.t, $0.r, $0.b, $0.worth + 0.8) } : titles)
        var out = [("Best", place(both, [], both.isEmpty ? [1] : sizes, people.isEmpty ? 0.6 : 0.15))]
        if !people.isEmpty { out.append(("Person", place(people, titles, sizes, 0.1))) }
        if var t = titles.first(where: { $0.r - $0.l <= 1 && $0.b - $0.t <= 1 }) { t.worth = 4; out.append(("Title", place([t], people, sizes, 0.1))) }
        out.append(("Middle", Cut(x: (W - 1) / 2 / W, y: (H - 1) / 2 / H, side: 1 / W)))
        return out
    }
}
