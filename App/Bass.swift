import AVFoundation
import MediaToolbox

/// Heavy bass while a song plays. The deep end is lifted by up to 36 dB, held by its own limiter and driven like an
/// amp so it stays fat, while the rest of the song steps back a little. At zero the sound passes through untouched.
final class Bass: @unchecked Sendable {
    static let shared = Bass()
    /// 0 to 1. It starts at 0, which is the song as it is. Written by the slider, read by the audio thread.
    nonisolated(unsafe) var amount: Float = min(1, max(0, UserDefaults.standard.float(forKey: "boost")))
    /// 0 to 1. Volume past what the phone normally gives, for the car. 0 is the song as it is.
    nonisolated(unsafe) var loud: Float = min(1, max(0, UserDefaults.standard.float(forKey: "loud")))
    /// 0 to 1. A big room around the song, for slowed + reverb. Not kept between launches.
    nonisolated(unsafe) var verb: Float = 0
    @MainActor func keep() { if Sounds.shared.usesSaved { return }; UserDefaults.standard.set(amount, forKey: "boost"); UserDefaults.standard.set(loud, forKey: "loud") }

    static func attach(to item: AVPlayerItem) async {
        guard let t = try? await item.asset.loadTracks(withMediaType: .audio).first, let m = mix(t) else { return }
        await MainActor.run { item.audioMix = m }
    }
    static func mix(_ track: AVAssetTrack) -> AVAudioMix? {
        var c = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(Engine()).toOpaque(),
            init: { _, info, out in out.pointee = info },
            finalize: { t in Unmanaged<Engine>.fromOpaque(MTAudioProcessingTapGetStorage(t)).release() },
            prepare: { t, _, f in Unmanaged<Engine>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().prepare(f.pointee) },
            unprepare: nil,
            process: { t, n, _, list, got, flags in
                guard MTAudioProcessingTapGetSourceAudio(t, n, list, flags, nil, got) == noErr else { return }
                Unmanaged<Engine>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().run(list, got.pointee)
            })
        guard let tap = plainTap(made { MTAudioProcessingTapCreate(kCFAllocatorDefault, &c, kMTAudioProcessingTapCreationFlag_PostEffects, $0) }) else { return nil }
        let p = AVMutableAudioMixInputParameters(track: track), m = AVMutableAudioMix()
        p.audioTapProcessor = tap
        m.inputParameters = [p]
        return m
    }

    // Older and newer Xcodes hand the tap over in different wrappers.
    private static func made<T>(_ f: (UnsafeMutablePointer<T?>) -> OSStatus) -> T? { var t: T?; return f(&t) == noErr ? t : nil }
    private static func plainTap(_ t: Unmanaged<MTAudioProcessingTap>?) -> MTAudioProcessingTap? { t?.takeRetainedValue() }
    private static func plainTap(_ t: MTAudioProcessingTap?) -> MTAudioProcessingTap? { t }

    struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        static func shelf(_ hz: Double, _ db: Double, _ sr: Double) -> Biquad {
            let A = pow(10, db / 40), w = 2 * .pi * hz / sr, c = cos(w), k = 2 * sqrt(A) * sin(w) / 2 * sqrt(2), n = (A + 1) + (A - 1) * c + k
            return Biquad(b0: Float(A * ((A + 1) - (A - 1) * c + k) / n), b1: Float(2 * A * ((A - 1) - (A + 1) * c) / n), b2: Float(A * ((A + 1) - (A - 1) * c - k) / n),
                          a1: Float(-2 * ((A - 1) + (A + 1) * c) / n), a2: Float(((A + 1) + (A - 1) * c - k) / n))
        }
        static func bell(_ hz: Double, _ db: Double, _ q: Double, _ sr: Double) -> Biquad {
            let A = pow(10, db / 40), w = 2 * .pi * hz / sr, c = cos(w), k = sin(w) / (2 * q), n = 1 + k / A
            return Biquad(b0: Float((1 + k * A) / n), b1: Float(-2 * c / n), b2: Float((1 - k * A) / n), a1: Float(-2 * c / n), a2: Float((1 - k / A) / n))
        }
        static func low(_ hz: Double, _ sr: Double) -> Biquad {
            let w = 2 * .pi * hz / sr, c = cos(w), k = sin(w) / sqrt(2), n = 1 + k
            return Biquad(b0: Float((1 - c) / 2 / n), b1: Float((1 - c) / n), b2: Float((1 - c) / 2 / n), a1: Float(-2 * c / n), a2: Float((1 - k) / n))
        }
        @inline(__always) func step(_ x: Float, _ z: inout (Float, Float)) -> Float {
            let y = b0 * x + z.0
            z.0 = b1 * x - a1 * y + z.1; z.1 = b2 * x - a2 * y
            return y
        }
    }
    private struct Memory { var a: (Float, Float) = (0, 0), b: (Float, Float) = (0, 0), c: (Float, Float) = (0, 0), d: (Float, Float) = (0, 0) }

    /// The classic Freeverb room: eight echoes that feed themselves, smeared by four more. One per side.
    final class Room {
        private let mem: UnsafeMutablePointer<Float>, sizes: [Int], starts: [Int]
        private var at = [Int](repeating: 0, count: 12), damp = [Float](repeating: 0, count: 8), low: Float = 0
        init(_ sr: Double, wider: Int) {
            sizes = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617, 556, 441, 341, 225].map { Int(Double($0 + wider) * sr / 44100) }
            var s: [Int] = [], n = 0
            for k in sizes { s.append(n); n += k }
            starts = s
            mem = .allocate(capacity: n); mem.initialize(repeating: 0, count: n)
        }
        deinit { mem.deallocate() }
        @inline(__always) func step(_ x: Float) -> Float {
            low += (x - low) * 0.035  // the deep end stays dry, or it turns to mud
            let feed = (x - low) * 0.03
            var out: Float = 0
            for k in 0..<8 {
                let p = mem + starts[k] + at[k], y = p.pointee
                out += y
                damp[k] = y * 0.75 + damp[k] * 0.25
                p.pointee = feed + damp[k] * 0.88
                at[k] += 1; if at[k] == sizes[k] { at[k] = 0 }
            }
            for k in 8..<12 {
                let p = mem + starts[k] + at[k], y = p.pointee
                p.pointee = out + y * 0.5
                out = y - out
                at[k] += 1; if at[k] == sizes[k] { at[k] = 0 }
            }
            return out
        }
    }
    final class Engine {
        private var rooms: [Room] = [], verb: Float = 0
        private var sr = 44100.0, ok = false, now: Float = 0, lowHeld: Float = 0, allHeld: Float = 0, loud: Float = 0, loudHeld: Float = 0
        private var split = Biquad.low(260, 44100)
        private var mem = [Memory](repeating: Memory(), count: 8)
        func prepare(_ f: AudioStreamBasicDescription) {
            sr = f.mSampleRate
            ok = f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
            for i in mem.indices { mem[i] = Memory() }
            split = Biquad.low(260, sr)
            rooms = (0..<2).map { Room(sr, wider: $0 * 23) }; verb = Bass.shared.verb
            lowHeld = 0; allHeld = 0; loudHeld = 0; now = Bass.shared.amount; loud = Bass.shared.loud
        }
        func run(_ list: UnsafeMutablePointer<AudioBufferList>, _ frames: CMItemCount) {
            let bufs = UnsafeMutableAudioBufferListPointer(list), want = Bass.shared.amount, wantLoud = Bass.shared.loud, wantVerb = Bass.shared.verb
            guard ok, frames > 0, want > 0.001 || now > 0.001 || wantLoud > 0.001 || loud > 0.001 || wantVerb > 0.001 || verb > 0.001 else { return }
            // Every channel as a start and a stride, whether they come mixed together or apart.
            var ch: [(UnsafeMutablePointer<Float>, Int)] = []
            for b in bufs { guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }; for k in 0..<Int(b.mNumberChannels) where ch.count < 8 { ch.append((p + k, Int(b.mNumberChannels))) } }
            let split = split, lowBack = Float(exp(-1 / (0.09 * sr))), allBack = Float(exp(-1 / (0.12 * sr))), loudBack = Float(exp(-1 / (0.05 * sr)))
            typealias Eight = (Float, Float, Float, Float, Float, Float, Float, Float)
            var full: Eight = (0, 0, 0, 0, 0, 0, 0, 0), deep = full
            var i = 0
            while i < frames {  // small steps, so dragging never clicks
                let end = min(i + 64, frames)
                now += (want - now) * 0.06
                if abs(want - now) < 0.0005 { now = want }
                loud += (wantLoud - loud) * 0.06
                if abs(wantLoud - loud) < 0.0005 { loud = wantLoud }
                verb += (wantVerb - verb) * 0.06
                if abs(wantVerb - verb) < 0.0005 { verb = wantVerb }
                let wet = verb * 1.5, dry = 1 - verb * 0.35, roomy = verb > 0
                // Up to 18 dB more. The peaks are held and rounded off, so quiet and loud parts both come up without crackling.
                let push = Float(pow(10, Double(loud) * 18 / 20)), loudIn = min(1, loud * 12), room: Float = 1.5, roof = 0.97 / tanh(room)
                // Half way is already heavy. The punch around 150 Hz is what small speakers can play.
                let d = 1 - pow(1 - Double(now), 1.7), punch = Biquad.bell(150, d * 11, 0.8, sr), shelf = Biquad.shelf(120, d * 26, sr), bell = Biquad.bell(55, d * 10, 0.7, sr), rest = Float(pow(10, -d * d * 10 / 20)), k = Float(0.3 + d * 2.4), fat = 0.93 / tanh(k), mixIn = max(min(1, now * 12), min(1, verb * 12))
                while i < end {
                    if roomy { for c in ch.indices where c < 2 && c < rooms.count { let p = ch[c].0 + i * ch[c].1; p.pointee = p.pointee * dry + rooms[c].step(p.pointee) * wet } }
                    withUnsafeMutableBytes(of: &full) { a in withUnsafeMutableBytes(of: &deep) { b in
                        let Y = a.bindMemory(to: Float.self), L = b.bindMemory(to: Float.self)
                        var top: Float = 0, peak: Float = 0
                        for c in ch.indices {
                            let x = (ch[c].0 + i * ch[c].1).pointee
                            Y[c] = punch.step(bell.step(shelf.step(x, &mem[c].a), &mem[c].b), &mem[c].d)
                            L[c] = split.step(Y[c], &mem[c].c)
                            top = max(top, abs(L[c]))
                        }
                        // Only the deep part is turned down when it gets too big, so the voice stays where it is.
                        lowHeld = max(top, lowHeld * lowBack)
                        let g: Float = lowHeld > 1 ? 1 / lowHeld : 1
                        for c in ch.indices { Y[c] = (Y[c] - L[c]) * rest + tanh(L[c] * g * k) * fat; peak = max(peak, abs(Y[c])) }
                        allHeld = max(peak, allHeld * allBack)
                        let h: Float = allHeld > 0.97 ? 0.97 / allHeld : 1
                        var most: Float = 0
                        for c in ch.indices { let x = (ch[c].0 + i * ch[c].1).pointee; Y[c] = x + (Y[c] * h - x) * mixIn; most = max(most, abs(Y[c]) * push) }
                        loudHeld = max(most, loudHeld * loudBack)
                        let q: Float = loudHeld > room ? room / loudHeld : 1
                        for c in ch.indices { (ch[c].0 + i * ch[c].1).pointee = Y[c] + (tanh(Y[c] * push * q) * roof - Y[c]) * loudIn }
                    } }
                    i += 1
                }
            }
        }
    }
}
