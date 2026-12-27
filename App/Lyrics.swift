import SwiftUI

struct Lyrics: Codable, Equatable {
    struct Line: Codable, Equatable { var at: Double?; var text: String }
    var lines: [Line] = []
    var timed: Bool { lines.contains { $0.at != nil } }

    /// Words with a time for each line, or plain ones when no version is as long as this song.
    static func find(_ title: String, _ artist: String, _ secs: Double, cut: Bool = false) async throws -> Lyrics {
        let name = title.replacing(/\s*[\(\[].*?[\)\]]/, with: "").replacing(/(?i)\s+(feat|ft|with)\b.*$/, with: "").trimmingCharacters(in: .whitespaces)
        let who = artist.components(separatedBy: ", ").first ?? ""
        let file = URL.cachesDirectory.appending(path: "words-" + Note.mark("\(name)|\(who)|\(Int(secs))|\(cut)") + ".json")
        if let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode(Lyrics.self, from: d) { return l }
        guard !name.isEmpty else { return Lyrics() }
        var found = who.isEmpty ? [] : try await Net.json("https://lrclib.net/api/search", ["track_name": name, "artist_name": who]).array
        if found.isEmpty { found = try await Net.json("https://lrclib.net/api/search", ["q": "\(who) \(name)"]).array }
        func plain(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
        let mine = plain(name), by = plain(who)
        found = found.filter { let t = plain($0["trackName"].string ?? ""), a = plain($0["artistName"].string ?? ""); return (t.contains(mine) || (t.count > 3 && mine.contains(t))) && (by.isEmpty || a.contains(by) || (a.count > 2 && by.contains(a))) }
        func off(_ j: JSON) -> Double { abs((j["duration"].double ?? 0) - secs) }
        found.sort { off($0) < off($1) }
        var out = Lyrics()
        if !cut, let s = found.first(where: { off($0) < 4 && !($0["syncedLyrics"].string ?? "").isEmpty })?["syncedLyrics"].string { out = read(s) }
        if out.lines.isEmpty, let s = found.first(where: { !($0["plainLyrics"].string ?? "").isEmpty })?["plainLyrics"].string { out.lines = s.components(separatedBy: "\n").map { Line(at: nil, text: $0) } }
        if !out.lines.isEmpty { try? JSONEncoder().encode(out).write(to: file) }
        return out
    }
    static func read(_ s: String) -> Lyrics {
        var l: [Line] = []
        for row in s.components(separatedBy: "\n") {
            let marks = row.matches(of: /\[(\d+):(\d+(?:\.\d+)?)\]/)
            guard let end = marks.last?.range.upperBound else { continue }
            for m in marks { l.append(Line(at: (Double(m.1) ?? 0) * 60 + (Double(m.2) ?? 0), text: row[end...].trimmingCharacters(in: .whitespaces))) }
        }
        return Lyrics(lines: l.sorted { ($0.at ?? 0) < ($1.at ?? 0) })
    }
}

/// Big words that follow the song. Tap a line to jump there.
struct LyricsView: View {
    @State private var player = Player.shared
    @State private var words: Lyrics?
    @State private var error: String?
    @State private var held = Date.distantPast
    @State private var again = 0
    private struct Ask: Equatable { let id: String?; let title: String?; let again: Int }
    var body: some View {
        let now = words?.timed == true ? words!.lines.lastIndex { ($0.at ?? .infinity) <= player.time + 0.25 } : nil
        ScrollViewReader { to in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: words?.timed == true ? 18 : 8) {
                    ForEach(Array((words?.lines ?? []).enumerated()), id: \.offset) { n, l in
                        if let at = l.at {
                            Button { held = .distantPast; player.seek(at); if !player.playing { player.toggle() } } label: {
                                Text(l.text.isEmpty ? "♪" : l.text).font(.title2.bold()).multilineTextAlignment(.leading).foregroundStyle(.white.opacity(n == now ? 1 : 0.35)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.plain).id(n)
                        } else { Text(l.text).font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.9)).frame(maxWidth: .infinity, alignment: .leading).id(n) }
                    }
                }.padding(.vertical, 60).padding(.horizontal, 30).animation(.easeOut(duration: 0.25), value: now)
            }
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, p in if p == .interacting { held = Date() } }
            .onChange(of: now) { _, n in if let n, Date().timeIntervalSince(held) > 4 { withAnimation(.smooth(duration: 0.5)) { to.scrollTo(n, anchor: UnitPoint(x: 0.5, y: 0.35)) } } }
        }
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
        .overlay {
            if let error { ContentUnavailableView { Label("Can't Load Lyrics", systemImage: "wifi.exclamationmark") } description: { Text(error) } actions: { Button("Try Again", systemImage: "arrow.clockwise") { again += 1 } } }
            else if words == nil { ProgressView() }
            else if words?.lines.isEmpty == true { ContentUnavailableView("No Lyrics", systemImage: "quote.bubble", description: Text("Nobody has written them down for this song yet.")) }
        }
        .task(id: Ask(id: player.item?.id, title: player.item?.title, again: again)) {
            words = nil; error = nil
            guard let i = player.item else { return }
            #if DEBUG
            if UserDefaults.standard.string(forKey: "check") == "lyrics" { words = Lyrics.read((0..<14).map { "[00:\(String(format: "%02d", $0 * 2)).00] Made up line number \($0) of this song" }.joined(separator: "\n")); return }
            #endif
            let s = Library.shared.songs.first { $0.id == i.id }
            do { words = try await Lyrics.find(i.title, i.artist, s?.duration ?? player.duration, cut: s?.cut == true) } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
