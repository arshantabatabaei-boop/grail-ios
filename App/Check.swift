#if DEBUG
import MediaPlayer
import AVFoundation
import SwiftUI

/// Simulator checks on made-up songs. Not in the real app.
@MainActor @Observable final class CheckShow { var song: Song?; var what = "" }
struct CheckSheet: View {
    let song: Song
    @State private var art: Art?
    @State private var keep: [ClosedRange<Double>]?
    var body: some View {
        switch Check.show.what {
        case "cover": NavigationStack { CoverPicker(query: "Drake", title: "Night Drive", artist: "Drake", now: Library.shared.cover(song), art: $art) }
        case "adjust": NavigationStack { CropView(source: try? Data(contentsOf: URL.documentsDirectory.appending(path: "wide.jpg")), art: $art) }
        case "cut": NavigationStack { CutView(song: song, keep: $keep) }
        case "clean": CleanView()
        default: EditView(song: song)
        }
    }
}
@MainActor enum Check {
    static let show = CheckShow()
    static func run(tab: Binding<Int>, open: Binding<Bool>) async {
        let d = UserDefaults.standard, lib = Library.shared, docs = URL.documentsDirectory
        guard let mode = d.string(forKey: "check") else { return }
        let demo = docs.appending(path: "Demo")
        lib.connect(demo)
        for _ in 0..<100 { try? await Task.sleep(for: .milliseconds(200)); if !lib.reading, !lib.songs.isEmpty { break } }
        if mode == "find" { tab.wrappedValue = 1; return }
        if ["play", "mini", "lyrics", "car", "queue"].contains(mode) { if let s = lib.songs.first(where: { $0.cover }) { Player.shared.play(s, in: lib.songs) }; if mode == "queue" { for s in lib.songs.suffix(2) { Player.shared.enqueue(s) } }; if mode != "mini" { try? await Task.sleep(for: .seconds(1)); open.wrappedValue = true }; return }
        if mode == "search" { tab.wrappedValue = 1; return }
        if ["edit", "cover", "adjust", "cut", "clean"].contains(mode) { show.what = mode; show.song = lib.songs.first { $0.cover }; return }
        guard mode == "test" else { return }
        var log: [String] = []
        func say(_ n: String, _ ok: Bool, _ x: String = "") { log.append("\(ok ? "PASS" : "FAIL") \(n) \(x)"); try? log.joined(separator: "\n").write(to: docs.appending(path: "result.txt"), atomically: true, encoding: .utf8) }
        func disk() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: demo.path)) ?? []).sorted() }
        say("read", lib.songs.count == disk().filter { !$0.hasSuffix("txt") }.count, "\(lib.songs.count) songs")
        for ext in ["mp3", "m4a"] {
            guard var s = lib.songs.first(where: { $0.file.hasSuffix(ext) && $0.duration > 15 }) else { say(ext, false, "missing"); continue }
            let id = s.id, first = s.file, secs = s.duration
            do {
                try await lib.save(s, .init(title: "New ’Name’", artist: "Someone"))
                s = lib.songs.first { $0.id == id }!
                var t = await Tagger.read(demo.appending(path: s.file))
                say(ext + " rename", t.title == "New ’Name’" && t.artist == "Someone" && s.file != first && !disk().contains(first) && abs(t.duration - secs) < 0.2, s.file)
                let second = s.file
                try await lib.save(s, .init(title: "New ’Name’", artist: "Someone"))
                s = lib.songs.first { $0.id == id }!
                say(ext + " fresh file name", s.file != second && s.file != first && disk().filter { $0 == s.file }.count == 1, s.file)
                try await lib.save(s, .init(title: Song.last + "Cut", artist: "X", keep: [0...4, 8...secs]))
                s = lib.songs.first { $0.id == id }!; t = await Tagger.read(demo.appending(path: s.file))
                say(ext + " cut", abs(t.duration - (secs - 4)) < 0.2 && t.title == Song.last + "Cut" && s.atBottom, "\(secs) to \(t.duration)")
                try await lib.save(s, .init(title: "Back", artist: "X", original: true))
                s = lib.songs.first { $0.id == id }!; t = await Tagger.read(demo.appending(path: s.file))
                say(ext + " original back", abs(t.duration - secs) < 0.2, "\(t.duration)")
                await lib.delete(s)
                say(ext + " delete", !disk().contains(s.file) && FileManager.default.fileExists(atPath: Library.originals.appending(path: s.kept).path))
            } catch { say(ext, false, "\(error)") }
        }
        // The Mac saves a song under a new name while this app has it open.
        if var s = lib.songs.first(where: { $0.duration > 15 }) {
            do {
                let id = s.id, old = s
                func mac(_ title: String, _ from: Song) async throws -> String {
                    let ext = (from.file as NSString).pathExtension, name = "Mac \(title).\(ext)", tmp = URL.temporaryDirectory.appending(path: "mac.\(ext)")
                    try await Tagger.write(demo.appending(path: from.file), to: tmp, Tags(title: title, artist: "Mac Artist", cover: await Tagger.read(demo.appending(path: from.file)).cover, note: Note(at: 1, hand: true, was: Library.trail(from))))
                    try FileManager.default.moveItem(at: tmp, to: demo.appending(path: name))
                    return name
                }
                func settle() async { while lib.reading { try? await Task.sleep(for: .milliseconds(50)) }; await lib.scan() }
                let n1 = try await mac("One", s)
                await settle()
                say("mid save not doubled", lib.songs.filter { $0.id == id }.count == 1 && !lib.songs.contains { $0.file == n1 })
                try FileManager.default.removeItem(at: demo.appending(path: s.file))
                await settle()
                s = lib.songs.first { $0.id == id }!
                say("mac rename followed", s.title == "One" && s.file == n1 && s.hand && lib.songs.filter { $0.file == n1 }.count == 1, s.file)
                let seen = s, n2 = try await mac("Two", s)
                try FileManager.default.removeItem(at: demo.appending(path: s.file))
                try await lib.save(seen, .init(title: seen.title, artist: "Phone Artist"))
                s = lib.songs.first { $0.id == id }!
                let t = await Tagger.read(demo.appending(path: s.file))
                say("both edits kept", t.title == "Two" && t.artist == "Phone Artist" && !disk().contains(n2) && t.note?.was.contains(Note.mark(n2)) == true && t.note?.hand == true && (t.cover?.count ?? 0) > 1000 && s.cover, "\(t.title) | \(t.artist) | \(t.note?.text ?? "no note")")
                say("one song still", s.was.contains(old.file) && lib.songs.filter { $0.id == id }.count == 1)
                await settle()
                say("no doubles", Set(lib.songs.map(\.file)).count == lib.songs.count && lib.songs.count == disk().filter { !$0.hasSuffix("txt") }.count)
            } catch { say("mac edits", false, "\(error)") }
        }
        for ext in ["mp3", "m4a"] {
            if let s = lib.songs.first(where: { $0.file.hasSuffix(ext) }) {
                do {
                    try await lib.save(s, .init(title: "Noté Æøå", artist: "X"))
                    let now = lib.songs.first { $0.id == s.id }!, t = await Tagger.read(demo.appending(path: now.file))
                    say(ext + " note", t.note?.was.last == Note.mark(s.file) && t.note?.hand == true, t.note?.text ?? "none")
                } catch { say(ext + " note", false, "\(error)") }
            }
        }
        say("boosts start off", Bass.shared.amount == 0 && Bass.shared.loud == 0, "\(Bass.shared.amount) \(Bass.shared.loud)")
        // Full bass on a real song: it must still play, and never go over the top.
        for ext in ["mp3", "m4a"] {
            guard let u = lib.songs.first(where: { $0.file.hasSuffix(ext) }).flatMap({ lib.url($0) }) else { continue }
            let a = AVURLAsset(url: u)
            guard let t = try? await a.loadTracks(withMediaType: .audio).first else { say("bass " + ext, false, "no track"); continue }
            var power: Float = 0
            func peak(_ v: Float, _ l: Float = 0) -> Float {
                Bass.shared.amount = v; Bass.shared.loud = l; power = 0
                var count: Float = 0
                guard let r = try? AVAssetReader(asset: a) else { return -1 }
                let o = AVAssetReaderAudioMixOutput(audioTracks: [t], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
                guard let m = Bass.mix(t) else { return -2 }
                o.audioMix = m; r.add(o); r.startReading()
                var top: Float = 0
                while let s = o.copyNextSampleBuffer(), let k = CMSampleBufferGetDataBuffer(s) {
                    var x = [Float](repeating: 0, count: CMBlockBufferGetDataLength(k) / 4)
                    let n = x.count * 4
                    x.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(k, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
                    top = max(top, x.map(abs).max() ?? 0); power += x.reduce(0) { $0 + $1 * $1 }; count += Float(x.count)
                }
                power = (power / max(count, 1)).squareRoot()
                return top
            }
            let off = peak(0), usual = power, full = peak(1), high = peak(0, 1), much = power, both = peak(1, 1)
            Bass.shared.amount = 0; Bass.shared.loud = 0
            say("volume " + ext, much > usual * 2 && high < 1 && both < 1, "level \(usual) to \(much), peak \(high), with bass \(both)")
            say("bass " + ext, off > 0.05 && full > off * 1.02 && full < 1, "peak \(off) to \(full)")
        }
        // The real player with full bass on: it has to keep moving.
        if let s = lib.songs.first(where: { $0.duration > 15 }) {
            Bass.shared.amount = 1; Bass.shared.loud = 1
            Player.shared.play(s, in: lib.songs)
            try? await Task.sleep(for: .seconds(4))
            let one = Player.shared.time
            Player.shared.seek(12); try? await Task.sleep(for: .seconds(2))
            say("plays with bass", one > 1.5 && Player.shared.time > 12.8, "\(one) then \(Player.shared.time)")
            Player.shared.stop(); Bass.shared.amount = 0; Bass.shared.loud = 0
        }
        // A YouTube preview while a song plays: the song must never come back, not even when play is pressed too early.
        if lib.songs.count > 1, let from = lib.url(lib.songs[1]) {
            let p = Player.shared, old = lib.songs[0], v = Video(id: "previewtest", title: "Preview", channel: "", length: "")
            let real = p.source, realStart = p.opening
            p.opening = { _ in nil }
            p.source = { _ in try await Task.sleep(for: .seconds(3)); return from }
            p.play(old, in: lib.songs); try? await Task.sleep(for: .seconds(2))
            p.preview(v); try? await Task.sleep(for: .seconds(1))
            let spins = p.loading
            p.preview(v); p.toggle(); try? await Task.sleep(for: .seconds(1))
            let quiet = !p.playing && p.time == 0
            try? await Task.sleep(for: .seconds(4))
            say("preview", spins && quiet && p.playing && p.item?.id == v.id && p.time > 0.8, "spinner \(spins), old song quiet \(quiet), then at \(p.time)")
            p.source = { _ in URL(string: "https://nothere.invalid/a.m4a")! }
            p.preview(Video(id: "brokentest1", title: "Broken", channel: "", length: "")); for _ in 0..<40 where lib.alert == nil { try? await Task.sleep(for: .milliseconds(500)) }
            say("preview error shown", lib.alert != nil && p.item == nil, lib.alert ?? "nothing"); lib.alert = nil
            // The opening first, then the whole song from the same place.
            p.opening = { _ in from }; p.source = { _ in try await Task.sleep(for: .seconds(3)); return from }
            p.preview(Video(id: "openingtest", title: "Opening", channel: "", length: "0:20")); try? await Task.sleep(for: .seconds(2))
            let early = p.playing && p.time > 0.3
            try? await Task.sleep(for: .seconds(2)); p.seek(p.duration - 1.5); try? await Task.sleep(for: .milliseconds(1000))
            say("opening then whole", early && p.playing && p.item?.id == "openingtest" && p.time > p.duration - 2.5, "early \(early), at \(p.time) of \(p.duration)")
            p.source = real; p.opening = realStart; p.stop()
        }
        // Slowed with reverb: time must pass slower, and the sound must stay under the top.
        if let s = lib.songs.first(where: { $0.duration > 15 }) {
            // As a person does it: the song plays, then the sliders move.
            Player.shared.play(s, in: lib.songs)
            Boost.speed.value = 0; Boost.reverb.value = 1
            try? await Task.sleep(for: .seconds(2))
            let a = Player.shared.time; try? await Task.sleep(for: .seconds(5))
            let went = Player.shared.time - a
            say("slowed", went > 2.8 && went < 4.2, "\(went) of 5 seconds")
            Boost.speed.value = 0.5; Boost.reverb.value = 0
            Player.shared.sleep(minutes: 0.05); try? await Task.sleep(for: .seconds(5))
            say("sleep timer", !Player.shared.playing && Player.shared.sleepAt == nil)
            Player.shared.stop()
            let e = PlaySong(); e.song = SongEntity(s); _ = try? await e.perform(); try? await Task.sleep(for: .seconds(2))
            say("siri plays", Player.shared.item?.id == s.id && Player.shared.playing); Player.shared.stop()
        }
        // A sound saved to one song comes back with it, survives a new name, and leaves the others alone.
        if lib.songs.count > 1 {
            let a = lib.songs[0], b = lib.songs[1], box = Sounds.shared, file = demo.appending(path: ".grail-sound.json")
            Player.shared.play(a, in: lib.songs)
            Boost.bass.value = 0.6; Boost.volume.value = 0.4; Boost.speed.value = 0.25; box.save(a)
            Player.shared.play(b, in: lib.songs)
            let plain = Boost.bass.value == 0 && Boost.speed.value == 0.5
            Player.shared.play(a, in: lib.songs)
            say("sound comes back", plain && abs(Boost.bass.value - 0.6) < 0.01 && abs(Boost.speed.value - 0.25) < 0.01, "\(box.of(a)?.text ?? "none")")
            Player.shared.stop()
            try? await lib.save(a, .init(title: "Renamed Again", artist: "X"))
            let a2 = lib.songs.first { $0.id == a.id }!
            say("sound after rename", a2.file != a.file && box.of(a2)?.bass == 0.6)
            var bk = (try? JSONDecoder().decode(Sounds.Book.self, from: Data(contentsOf: file))) ?? .init()
            say("sound file", bk.songs[Note.mark(a.file)]?.loud == 0.4)
            bk.songs[Note.mark(a2.file)] = Sound(at: Int(Date().timeIntervalSince1970) + 5, bass: 0.9, loud: 0, speed: 0.5, verb: 0)
            try? JSONEncoder().encode(bk).write(to: file); await lib.scan()
            say("sound from the Mac", box.of(a2)?.bass == 0.9)
            box.remove(a2)
            say("sound removed", box.of(a2) == nil && Boost.bass.value == 0)
            // Sliders are only heard: nothing is saved by itself, and the next song starts at its normal volume and speed.
            Player.shared.play(b, in: lib.songs)
            let n = b.name, disk0 = try? Data(contentsOf: file)
            Boost.volume.value = 0.8; Boost.speed.value = 0.25; Boost.reverb.value = 0.4; Boost.bass.value = 0.3; try? await Task.sleep(for: .milliseconds(700))
            say("nothing saved by itself", box.of(b) == nil && b.label == n && Player.shared.item?.title == n && (try? Data(contentsOf: file)) == disk0)
            await lib.scan()
            say("sliders last for the song", Boost.volume.value > 0.79 && Boost.speed.value < 0.26)
            Player.shared.play(a2, in: lib.songs)
            say("next song starts normal", Boost.volume.value == 0 && Boost.speed.value == 0.5 && Boost.reverb.value == 0 && abs(Boost.bass.value - 0.3) < 0.01, "volume \(Boost.volume.value) speed \(Boost.speed.value) bass \(Boost.bass.value)")
            Player.shared.play(b, in: lib.songs)
            say("still normal when back", Boost.volume.value == 0 && Boost.speed.value == 0.5)
            // Save puts it in the song, and its name says so.
            Boost.bass.value = 0; Boost.speed.value = 0.25; box.save(b)
            say("name follows saved sound", b.label == n + " (Slowed)" && Player.shared.item?.title == n + " (Slowed)", b.label)
            box.remove(b)
            say("name goes back", b.label == n && Player.shared.item?.title == n && Boost.speed.value == 0.5)
            // Repeat plays the same song again, and Next still moves on.
            let was = Player.shared.repeats; Player.shared.repeats = true
            Player.shared.seek(Player.shared.duration - 1.5); try? await Task.sleep(for: .seconds(4))
            let again = Player.shared.item?.id == b.id && Player.shared.playing && Player.shared.time > 0.3 && Player.shared.time < 6
            Player.shared.skip(1)
            say("repeat", again && Player.shared.item?.id != b.id); Player.shared.repeats = false
            _ = try? await RepeatSong().perform(); let on = Player.shared.repeats, told = MPRemoteCommandCenter.shared().changeRepeatModeCommand.currentRepeatType == .one
            _ = try? await RepeatSong().perform()
            say("repeat shortcut", on && told && !Player.shared.repeats); Player.shared.repeats = was
            // The queue comes first, in order, then the list goes on where it was.
            let q = lib.songs, p = Player.shared
            if q.count > 4 {
                p.stop(); p.play(q[0], in: q); p.enqueue(q[3]); p.enqueue(q[4]); p.enqueue(q[2], first: true)
                let plan = p.queue.map(\.song) == [q[2].id, q[3].id, q[4].id] && p.coming().first?.id == q[1].id
                p.seek(p.duration - 1.2); try? await Task.sleep(for: .seconds(4))
                let a = p.item?.id == q[2].id && p.playing
                p.skip(1); let b2 = p.item?.id == q[3].id
                p.back(); let c = p.item?.id == q[0].id
                p.skip(1); let d2 = p.item?.id == q[4].id && p.queue.isEmpty
                p.skip(1); let e = p.item?.id == q[1].id
                p.skip(1); let f = p.item?.id == q[2].id
                say("queue", plan && a && b2 && c && d2 && e && f, "\(plan) \(a) \(b2) \(c) \(d2) \(e) \(f)")
                p.enqueue(q[0]); p.enqueue(q[0]); p.enqueue(q[1]); p.reorder([2], 0); p.dequeue([1])
                say("queue moved and removed", p.queue.map(\.song) == [q[1].id, q[0].id]); p.clearQueue()
                p.stop(); p.enqueue(q[1]); try? await Task.sleep(for: .seconds(1.5))
                say("queue starts when silent", p.item?.id == q[1].id && p.playing && p.queue.isEmpty)
            }
            // Another app takes the sound. This is only the message iOS sends, not a real second app.
            func cut() { NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]) }
            let kept = p.over; p.over = true
            p.stop(); p.play(q[0], in: q); try? await Task.sleep(for: .seconds(1)); cut(); try? await Task.sleep(for: .seconds(1))
            let shares = p.mixing && p.playing && AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers)
            p.front(); try? await Task.sleep(for: .milliseconds(500)); let alone = !p.mixing && p.playing
            p.pause(); try? await Task.sleep(for: .milliseconds(300)); cut(); try? await Task.sleep(for: .seconds(1)); let still = !p.mixing && !p.playing
            p.over = false; p.toggle(); try? await Task.sleep(for: .milliseconds(500)); cut(); try? await Task.sleep(for: .seconds(1)); let off = !p.mixing
            say("plays over other apps", shares && alone && still && off, "shares \(shares), alone again \(alone), paused stays paused \(still), off \(off)"); p.over = kept
            say("name never doubled", Sound.named("A (Slowed)", Sound(speed: 0.2)) == "A (Slowed)" && Sound.named("A (Slowed)", Sound(verb: 0.5)) == "A (Remix)" && Sound.named("A (slowed)", Sound(speed: 0.2)) == "A (slowed)" && Sound.named("A", Sound(bass: 0.9)) == "A")
            Player.shared.stop()
        }
        do { let l = try await Lyrics.find("SOD", "Drake", 202); say("lyrics", l.lines.count > 20, "\(l.lines.count) lines, timed \(l.timed)") } catch { say("lyrics", false, error.localizedDescription) }
        do { let l = try await Lyrics.find("Passionfruit", "Drake", 298); say("timed lyrics", l.timed && l.lines.count > 20, "\(l.lines.count) lines") } catch { say("timed lyrics", false, error.localizedDescription) }
        await ForYou.shared.load(again: true)
        say("for you", ForYou.shared.videos.count > 8, "\(ForYou.shared.videos.count) songs \(ForYou.shared.error ?? "")")
        say("mark", Note.mark("Drake - Søn.mp3") == "04d3714456", Note.mark("Drake - Søn.mp3"))
        let p1 = await Pin.shared.find(["Drake", "Drake aesthetic"]), p2 = await Pin.shared.find([], next: p1.next)
        try? await Task.sleep(for: .seconds(1))
        say("pinterest", p1.found.count > 10 && p2.found.count > 10, "\(p1.found.count) then \(p2.found.count) pins " + ((try? String(contentsOf: docs.appending(path: "Network log.txt"), encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.contains("pinterest") }.joined(separator: " / "))
        do { _ = try await Net.json("https://nothere.invalid/x", [:]); say("error shown", false) } catch { say("error shown", Net.down != nil, error.localizedDescription) }
        try? await Task.sleep(for: .seconds(1))
        say("network log", ((try? String(contentsOf: docs.appending(path: "Network log.txt"), encoding: .utf8)) ?? "").contains("nothere.invalid error"))
        say("no half files", !disk().contains { $0.contains("grailpart") })
        let v = Video(id: "TmhYz3YKIJ8", title: "", channel: "", length: ""), n = lib.songs.count
        lib.add([v])
        for _ in 0..<240 { try? await Task.sleep(for: .milliseconds(500)); if lib.jobs.isEmpty || lib.jobs.contains(where: { $0.error != nil }) { break } }
        say("youtube", lib.songs.count == n + 1, lib.jobs.first?.error.map { $0 + " [" + Tube.why + "]" } ?? lib.songs.last.map { "\($0.title) | \($0.artist) | \($0.duration) | cover \($0.cover)" } ?? "")
        log.append("DONE"); try? log.joined(separator: "\n").write(to: docs.appending(path: "result.txt"), atomically: true, encoding: .utf8)
    }
}
#endif
