import SwiftUI

struct Song: Identifiable, Codable, Hashable {
    var id = UUID().uuidString
    var file: String
    var size: Int
    var changed: Double
    var title = ""
    var artist = ""
    var duration = 0.0
    var rev = 0
    var cover = false
    var was: [String] = []
    var hand = false
    var kept = ""
    var added = Date().timeIntervalSince1970
    static let last = "\u{1160}"  // invisible, no width, sorts after Z in Spotify too
    var name: String { title.hasPrefix(Song.last) ? String(title.dropFirst()) : title }
    var atBottom: Bool { title.hasPrefix(Song.last) }
}

struct Job: Identifiable {
    let id: String
    var video: Video
    var step = "Waiting"
    var progress = 0.0
    var error: String?
}

@MainActor @Observable final class Library {
    static let shared = Library()
    private(set) var songs: [Song] = []
    private(set) var jobs: [Job] = []
    private(set) var folder: URL?
    private(set) var reading = false
    var alert: String?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var running = 0

    nonisolated static let home = URL.applicationSupportDirectory.appending(path: "Grail")
    nonisolated static let originals = URL.documentsDirectory.appending(path: "Originals")
    nonisolated static func coverFile(_ s: Song) -> URL { home.appending(path: "covers/\(s.id)-\(s.rev).jpg") }
    nonisolated static func wholeFile(_ id: String) -> URL { home.appending(path: "whole/\(id).jpg") }
    func cover(_ s: Song) -> URL? { s.cover ? Library.coverFile(s) : nil }
    func url(_ s: Song) -> URL? { folder?.appending(path: s.file) }

    init() {
        for d in ["covers", "whole"] { try? FileManager.default.createDirectory(at: Library.home.appending(path: d), withIntermediateDirectories: true) }
        try? FileManager.default.createDirectory(at: Library.originals, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: Library.home.appending(path: "songs.json")) { songs = (try? JSONDecoder().decode([Song].self, from: d)) ?? [] }
        if let b = UserDefaults.standard.data(forKey: "folder") {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale), u.startAccessingSecurityScopedResource() || FileManager.default.isReadableFile(atPath: u.path) {
                folder = u
                if stale { remember(u) }
            }
        }
    }
    private func remember(_ u: URL) { if let b = try? u.bookmarkData() { UserDefaults.standard.set(b, forKey: "folder") } }
    nonisolated static func looksRight(_ u: URL) -> Bool {
        let n = (try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []
        return n.contains { $0.hasSuffix(".txt") || audio.contains(($0 as NSString).pathExtension.lowercased()) }
    }
    func connect(_ u: URL) { let ok = u.startAccessingSecurityScopedResource(); if folder != u || !ok { folder?.stopAccessingSecurityScopedResource() }; folder = u; remember(u); Task { await scan() } }
    private func store() {
        let s = songs
        Task.detached(priority: .utility) { try? JSONEncoder().encode(s).write(to: Library.home.appending(path: "songs.json"), options: .atomic) }
    }

    // MARK: reading Spotify's folder

    nonisolated static let audio: Set<String> = ["mp3", "m4a", "mp4", "m4p"]
    nonisolated static func stamp(_ u: URL) -> (Int, Double)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return nil }
        return ((a[.size] as? Int) ?? 0, (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }
    func scan() async {
        guard let folder, !reading else { return }
        reading = true
        defer { reading = false }
        guard let names = await Task.detached(operation: { try? FileManager.default.contentsOfDirectory(atPath: folder.path) }).value else {
            alert = "Grail can't open Spotify's folder any more. Connect it again in the menu."; return
        }
        let here = names.filter { !$0.hasPrefix(".") && Library.audio.contains(($0 as NSString).pathExtension.lowercased()) }
        let set = Set(here)
        songs.removeAll { !set.contains($0.file) }
        for n in here {
            let u = folder.appending(path: n)
            guard let (size, time) = Library.stamp(u) else { continue }
            let i = songs.firstIndex { $0.file == n }
            if let i, songs[i].size == size, abs(songs[i].changed - time) < 1 { continue }
            var s = i.map { songs[$0] } ?? Song(file: n, size: size, changed: time, added: time)
            s.size = size; s.changed = time
            let old = s
            s = await Task.detached(priority: .userInitiated) { [s] in
                var s = s
                let t = await Tagger.read(u), guess = Names.split((n as NSString).deletingPathExtension)
                s.title = t.title.isEmpty ? guess.title : t.title
                s.artist = t.artist.isEmpty ? guess.artist : t.artist
                s.duration = t.duration; s.rev += 1; s.cover = false
                if let c = t.cover, !c.isEmpty { s.cover = (try? c.write(to: Library.coverFile(s), options: .atomic)) != nil }
                return s
            }.value
            try? FileManager.default.removeItem(at: Library.coverFile(old))
            if let i = songs.firstIndex(where: { $0.id == s.id }) { songs[i] = s } else if !songs.contains(where: { $0.file == n }) { songs.append(s) }
        }
        store()
    }

    // MARK: writing to it

    /// A file name this song never had. Spotify keeps the old title and cover for a name it already knows.
    nonisolated static func fresh(_ title: String, _ artist: String, _ ext: String, was: [String], in folder: URL) -> String {
        let there = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let taken = Set((there + was).map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        var base = (artist.isEmpty ? title : "\(artist) - \(title)").precomposedStringWithCanonicalMapping
        base = String(base.map { "/\\:".contains($0) || $0.isNewline ? "_" : $0 }).trim(" .")
        while base.utf8.count > 180 { base.removeLast() }
        if base.isEmpty { base = "Song" }
        var name = "\(base).\(ext)", n = 1
        while taken.contains(name.lowercased()) { n += 1; name = "\(base) (\(n)).\(ext)" }
        return name
    }
    /// Copied in under a hidden name first, so Spotify never sees half a song.
    nonisolated static func place(_ file: URL, as name: String, in folder: URL) throws -> (Int, Double) {
        let part = folder.appending(path: ".\(UUID().uuidString).grailpart"), dst = folder.appending(path: name)
        do {
            try FileManager.default.copyItem(at: file, to: part)
            try FileManager.default.moveItem(at: part, to: dst)
        } catch { try? FileManager.default.removeItem(at: part); throw error }
        return stamp(dst) ?? (0, 0)
    }
    nonisolated static func backup(_ s: Song, _ src: URL) throws -> String {
        if !s.kept.isEmpty, FileManager.default.fileExists(atPath: originals.appending(path: s.kept).path) { return s.kept }
        let n = fresh((s.file as NSString).deletingPathExtension, "", (s.file as NSString).pathExtension, was: [], in: originals)
        try FileManager.default.copyItem(at: src, to: originals.appending(path: n))
        return n
    }

    struct Change { 
        var title: String
        var artist: String
        var cover: Data?
        var whole: Data?
        var keep: [ClosedRange<Double>]?
        var original = false
        var hand = true
    }
    func save(_ s: Song, _ c: Change) async throws {
        guard let folder, let src = url(s) else { throw Friendly("Connect Spotify's folder first.") }
        guard let st = Library.stamp(src), st.0 == s.size else { await scan(); throw Friendly("This song changed in the meantime. Try again.") }
        let new: Song = try await Task.detached(priority: .userInitiated) {
            var n = s
            n.kept = try Library.backup(s, src)
            let from = c.original ? Library.originals.appending(path: n.kept) : src
            let old = s.cover ? try? Data(contentsOf: Library.coverFile(s)) : nil
            let tags = Tags(title: c.title, artist: c.artist, cover: c.cover ?? old)
            let ext = c.keep != nil || from.pathExtension.lowercased() != "mp3" ? "m4a" : "mp3"
            let tmp = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            if let k = c.keep { try await Tagger.cut(from, to: tmp, keep: k, tags) } else { try await Tagger.write(from, to: tmp, tags) }
            let name = Library.fresh(c.title, c.artist, ext, was: s.was + [s.file], in: folder)
            (n.size, n.changed) = try Library.place(tmp, as: name, in: folder)
            try? FileManager.default.removeItem(at: src)  // the new file is safely there
            n.was = (s.was + [s.file]).suffix(40); n.file = name
            n.title = c.title; n.artist = c.artist; n.rev += 1; n.hand = s.hand || c.hand
            if c.keep != nil || c.original { n.duration = await Tagger.read(folder.appending(path: name)).duration }
            if let d = tags.cover { n.cover = (try? d.write(to: Library.coverFile(n), options: .atomic)) != nil }
            if let w = c.whole { try? w.write(to: Library.wholeFile(s.id), options: .atomic) }
            try? FileManager.default.removeItem(at: Library.coverFile(s))
            return n
        }.value
        if let i = songs.firstIndex(where: { $0.id == s.id }) { songs[i] = new } else { songs.append(new) }
        store()
        Player.shared.moved(new)
    }
    func delete(_ s: Song) async {
        guard let u = url(s) else { return }
        do {
            try await Task.detached { _ = try Library.backup(s, u); try FileManager.default.removeItem(at: u) }.value
            Player.shared.gone(s.id)
            songs.removeAll { $0.id == s.id }
            store()
        } catch { alert = "\(s.name) couldn't be deleted. \(error.localizedDescription)" }
    }

    // MARK: adding from YouTube

    func has(_ v: Video) -> Bool { jobs.contains { $0.id == v.id && $0.error == nil } || done.contains(v.id) }
    private(set) var done: Set<String> = []
    func add(_ vs: [Video]) {
        for v in vs where !has(v) { jobs.removeAll { $0.id == v.id }; jobs.append(Job(id: v.id, video: v)) }
        pump()
    }
    func retry(_ j: Job) { jobs.removeAll { $0.id == j.id }; add([j.video]) }
    func cancel(_ j: Job) { tasks[j.id]?.cancel(); jobs.removeAll { $0.id == j.id } }
    private func set(_ id: String, _ f: (inout Job) -> Void) { if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) } }
    private func pump() {
        while running < 2, let j = jobs.first(where: { tasks[$0.id] == nil && $0.error == nil }) {
            running += 1
            let bg = UIApplication.shared.beginBackgroundTask(withName: j.id)
            tasks[j.id] = Task {
                do { try await fetch(j.video); done.insert(j.id); jobs.removeAll { $0.id == j.id } }
                catch { if !Task.isCancelled { set(j.id) { $0.error = error.localizedDescription } } }
                running -= 1; tasks[j.id] = nil
                UIApplication.shared.endBackgroundTask(bg)
                pump()
            }
        }
    }
    private func fetch(_ v0: Video) async throws {
        guard let folder else { throw Friendly("Connect Spotify's folder first.") }
        let id = v0.id
        set(id) { $0.step = "Finding the song"; $0.error = nil }
        let v = v0.title.isEmpty ? try await Tube.info(id) : v0
        set(id) { $0.video = v }
        let dir = URL.temporaryDirectory.appending(path: "job-\(id)")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // The name and the cover are found while the sound downloads, so they cost no extra time.
        async let name = Task.detached { let s = Names.split(v.title, channel: v.channel); return await Names.real(s.title, s.artist, raw: v.title) { try await Tube.search($0).prefix(12).map { ($0.title, $0.channel) } } }.value
        async let art = Task.detached { await Library.thumb(id) }.value
        let raw = dir.appending(path: "raw.m4a"), out = dir.appending(path: "out.m4a")
        let sound = try await Tube.sound(id)
        set(id) { $0.step = "Downloading" }
        try await Tube.download(sound, to: raw) { p in Task { @MainActor in self.set(id) { $0.progress = p } } }
        set(id) { $0.step = "Adding to Spotify" }
        let n = await name, a = await art
        try Task.checkCancellation()
        let song: Song = try await Task.detached(priority: .userInitiated) {
            try await Tagger.write(raw, to: out, Tags(title: n.title, artist: n.artist, cover: a?.square))
            let f = Library.fresh(n.title, n.artist, "m4a", was: [], in: folder), secs = await Tagger.read(out).duration, st = try Library.place(out, as: f, in: folder)
            var s = Song(file: f, size: st.0, changed: st.1, title: n.title, artist: n.artist, duration: secs)
            if let a { s.cover = (try? a.square.write(to: Library.coverFile(s))) != nil; try? a.whole.write(to: Library.wholeFile(s.id)) }
            return s
        }.value
        songs.removeAll { $0.file == song.file }
        songs.append(song)
        store()
    }
    nonisolated static func thumb(_ id: String) async -> (whole: Data, square: Data)? {
        for n in ["maxresdefault", "sddefault", "hqdefault"] {
            if let d = try? await Net.data(URL(string: "https://i.ytimg.com/vi/\(id)/\(n).jpg")!), let c = Pic.cover(d) { return c }
        }
        return nil
    }
}

struct Found: Identifiable, Hashable { let id: String, label: String, full: URL, thumb: URL, group: String }
enum CoverSearch {
    static func find(_ q: String) async -> [Found] {
        func u(_ s: String?) -> URL? { s.flatMap(URL.init) }
        async let a = try? Net.json("https://itunes.apple.com/search", ["term": q, "entity": "song", "limit": "25"])
        async let b = try? Net.json("https://itunes.apple.com/search", ["term": q, "entity": "album", "limit": "15"])
        async let c = try? Net.json("https://api.deezer.com/search", ["q": q, "limit": "25"])
        async let d = try? Net.json("https://api.deezer.com/search/artist", ["q": q, "limit": "4"])
        async let e = try? Tube.search(q)
        var lanes: [[Found]] = []
        for j in [await a, await b] {
            lanes.append((j?["results"].array ?? []).compactMap { x in
                guard let s = x["artworkUrl100"].string, let f = u(s.replacingOccurrences(of: "100x100bb", with: "1400x1400bb")), let t = u(s.replacingOccurrences(of: "100x100bb", with: "300x300bb")) else { return nil }
                return Found(id: f.absoluteString, label: "\(x["trackName"].string ?? x["collectionName"].string ?? ""), \(x["artistName"].string ?? "")", full: f, thumb: t, group: "Covers")
            })
        }
        lanes.append(((await c)?["data"].array ?? []).compactMap { x in
            guard let f = u(x["album"]["cover_xl"].string), let t = u(x["album"]["cover_medium"].string) else { return nil }
            return Found(id: f.absoluteString, label: "\(x["title"].string ?? ""), \(x["artist"]["name"].string ?? "")", full: f, thumb: t, group: "Covers")
        })
        lanes.append((await e ?? []).compactMap { v in Found(id: v.id, label: v.title, full: URL(string: "https://i.ytimg.com/vi/\(v.id)/maxresdefault.jpg")!, thumb: v.thumb, group: "Videos") })
        lanes.append(((await d)?["data"].array ?? []).compactMap { x in
            guard let f = u(x["picture_xl"].string), let t = u(x["picture_medium"].string), !f.path.contains("/artist//") else { return nil }
            return Found(id: f.absoluteString, label: x["name"].string ?? "", full: f, thumb: t, group: "Artists")
        })
        var out: [Found] = []
        for i in 0..<(lanes.map(\.count).max() ?? 0) { for l in lanes where i < l.count { out.append(l[i]) } }
        return Tube.unique(out)
    }
    static func get(_ f: Found) async throws -> (whole: Data, square: Data) {
        if f.group == "Videos" { if let c = await Library.thumb(f.id) { return c } }
        else if let c = Pic.cover(try await Net.data(f.full)) { return c }
        throw Friendly("That picture didn't open.")
    }
}
