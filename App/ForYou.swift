import SwiftUI

/// Songs to start from before anything is typed: more by the artists already in the library, leaks included.
/// The last list is kept, so the page is never empty while a new one loads.
@MainActor @Observable final class ForYou {
    static let shared = ForYou()
    private(set) var videos: [Video] = []
    private(set) var busy = false
    var asked: String?  // a playlist shared from another app
    private(set) var error: String?
    @ObservationIgnored private var at = Date.distantPast
    private static let file = Library.home.appending(path: "foryou.json")
    init() { if let d = try? Data(contentsOf: ForYou.file) { videos = (try? JSONDecoder().decode([Video].self, from: d)) ?? [] } }

    func load(again: Bool = false) async {
        guard !busy, again || videos.isEmpty || Date().timeIntervalSince(at) > 1800 else { return }
        busy = true; error = nil
        defer { busy = false }
        let songs = Library.shared.songs
        var count: [String: Int] = [:]
        for s in songs { for a in Names.people(s.artist) where a.count > 1 { count[a, default: 0] += 1 } }
        // The artists you have most of come up most, but not always the same ones.
        var who = count.sorted { Double($0.value) * .random(in: 0.4...1) > Double($1.value) * .random(in: 0.4...1) }.prefix(5).map(\.key)
        if who.isEmpty { who = ["Drake", "Gunna", "Young Thug", "Travis Scott"] }
        let ends = ["unreleased", "new song", "leak", "official audio", ""].shuffled()
        let asks = who.enumerated().map { "\($1) \(ends[$0 % ends.count])".trimmingCharacters(in: .whitespaces) }
        let lanes: [Result<[Video], Error>] = await withTaskGroup(of: (Int, Result<[Video], Error>).self) { g in
            for (i, q) in asks.enumerated() { g.addTask { do { return (i, .success(try await Tube.search(q))) } catch { return (i, .failure(error)) } } }
            var out = [Result<[Video], Error>](repeating: .success([]), count: asks.count)
            for await (i, r) in g { out[i] = r }
            return out
        }
        let have = songs.map { plainName($0.name) }.filter { $0.count > 3 }
        let lists = lanes.map { l in ((try? l.get()) ?? []).filter { v in
            let p = v.length.split(separator: ":").compactMap { Int($0) }, secs = p.reduce(0) { $0 * 60 + $1 }, t = plainName(v.title)
            return secs > 60 && secs < 720 && !have.contains { t.contains($0) }
        }.prefix(9) }
        var mix: [Video] = []
        for i in 0..<9 { for l in lists where i < l.count { mix.append(l[l.startIndex + i]) } }
        mix = Tube.unique(mix)
        if mix.isEmpty {
            if videos.isEmpty { for case .failure(let e) in lanes { error = e.localizedDescription; break } }
            return
        }
        videos = mix; at = Date()
        try? JSONEncoder().encode(mix).write(to: ForYou.file, options: .atomic)
    }
    private func plainName(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
}
