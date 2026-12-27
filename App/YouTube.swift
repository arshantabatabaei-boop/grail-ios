import Foundation
import YouTubeKit

struct Video: Identifiable, Hashable, Codable { let id: String; let title: String; let channel: String; let length: String; var seconds: Double { length.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }; var thumb: URL { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")! } }
struct Playlist: Identifiable, Hashable { let id: String; let title: String; let by: String; let count: String; let thumb: URL? }

enum Tube {
    nonisolated(unsafe) static var why = ""  // the exact refusal, for the checks
    static let context: [String: Any] = ["client": ["clientName": "WEB", "clientVersion": "2.20251201.01.00", "hl": "en", "gl": "US"]]
    static func text(_ j: JSON) -> String { j["simpleText"].string ?? j["content"].string ?? j["runs"].array.compactMap { $0["text"].string }.joined() }

    static func search(_ q: String) async throws -> [Video] {
        let r = try await Net.post("https://www.youtube.com/youtubei/v1/search?prettyPrint=false", ["context": context, "query": q, "params": "EgIQAQ%3D%3D"])
        return unique(r.all("videoRenderer").compactMap { v in
            guard let id = v["videoId"].string, let len = v["lengthText"]["simpleText"].string else { return nil }  // no length: a live stream
            return Video(id: id, title: text(v["title"]), channel: text(v["ownerText"]), length: len)
        })
    }
    static func playlists(_ q: String) async throws -> [Playlist] {
        let r = try await Net.post("https://www.youtube.com/youtubei/v1/search?prettyPrint=false", ["context": context, "query": q, "params": "EgIQAw%3D%3D"])
        let new: [Playlist] = r.all("lockupViewModel").compactMap { v in
            guard let id = v["contentId"].string, id.hasPrefix("PL") || id.hasPrefix("OL") || id.hasPrefix("RD") else { return nil }
            let meta = v["metadata"]["lockupMetadataViewModel"], parts = meta.all("metadataParts").flatMap(\.array).map { text($0["text"]) }
            return Playlist(id: id, title: text(meta["title"]), by: parts.first ?? "", count: v.all("thumbnailBadgeViewModel").compactMap { $0["text"].string }.first ?? "",
                            thumb: v.all("sources").first?[0]["url"].string.flatMap(URL.init))
        }
        let old: [Playlist] = r.all("playlistRenderer").compactMap { v in
            v["playlistId"].string.map { Playlist(id: $0, title: text(v["title"]), by: text(v["shortBylineText"]), count: (v["videoCount"].string ?? "") + " videos", thumb: v.all("thumbnails").first?[0]["url"].string.flatMap(URL.init)) }
        }
        return unique(new + old)
    }
    static func songs(in list: String) async throws -> [Video] {
        var r = try await Net.post("https://www.youtube.com/youtubei/v1/browse?prettyPrint=false", ["context": context, "browseId": "VL" + list])
        var out: [Video] = []
        for _ in 0..<5 {  // up to about 500 songs
            out += r.all("lockupViewModel").compactMap { v in
                guard let id = v["contentId"].string, id.count == 11, let len = v.all("thumbnailBadgeViewModel").compactMap({ $0["text"].string }).first(where: { $0.contains(":") }) else { return nil }
                let m = v["metadata"]["lockupMetadataViewModel"]
                return Video(id: id, title: text(m["title"]), channel: m.all("metadataParts").flatMap(\.array).map { text($0["text"]) }.first ?? "", length: len)
            }
            out += r.all("playlistVideoRenderer").compactMap { v in
                guard let id = v["videoId"].string, let len = v["lengthText"]["simpleText"].string else { return nil }  // no length: deleted or private
                return Video(id: id, title: text(v["title"]), channel: text(v["shortBylineText"]), length: len)
            }
            guard let more = r.all("continuationCommand").compactMap({ $0["token"].string }).last(where: { !$0.isEmpty }), !out.isEmpty else { break }
            let was = out.count
            r = try await Net.post("https://www.youtube.com/youtubei/v1/browse?prettyPrint=false", ["context": context, "continuation": more])
            if r.all("playlistVideoRenderer").isEmpty && r.all("lockupViewModel").isEmpty || was > 500 { break }
        }
        return unique(out)
    }
    static func unique<T: Identifiable>(_ a: [T]) -> [T] { var s = Set<T.ID>(); return a.filter { s.insert($0.id).inserted } }

    enum Link { case video(String), list(String) }
    static func link(_ s: String) -> Link? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: t.contains("://") ? t : "https://" + t), let h = c.host,
              ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be"].contains(h) else { return nil }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let p = c.path.split(separator: "/").map(String.init)
        let id = h == "youtu.be" ? p.first : q["v"] ?? (["shorts", "live", "embed"].contains(p.first ?? "") ? p.last : nil)
        if let id, id.count == 11 { return .video(id) }
        return q["list"].map { .list($0) }
    }
    static func info(_ id: String) async throws -> Video {
        let j = try await Net.json("https://www.youtube.com/oembed", ["url": "https://www.youtube.com/watch?v=\(id)", "format": "json"])
        return Video(id: id, title: j["title"].string ?? "Untitled", channel: j["author_name"].string ?? "", length: "")
    }

    /// The quick way: YouTube's own iPhone app gets plain addresses in a fraction of a second. Some songs only give their first part this way.
    static func quick(_ id: String) async -> (url: URL, size: Int)? {
        var r = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        r.httpMethod = "POST"; r.timeoutInterval = 8
        for (k, v) in ["Content-Type": "application/json", "X-YouTube-Client-Name": "5", "X-YouTube-Client-Version": "21.02.3", "User-Agent": "com.google.ios.youtube/21.02.3 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"] { r.setValue(v, forHTTPHeaderField: k) }
        let app: [String: Any] = ["clientName": "IOS", "clientVersion": "21.02.3", "hl": "en", "gl": "US", "deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["videoId": id, "contentCheckOk": true, "racyCheckOk": true, "context": ["client": app]] as [String: Any])
        guard let (d, _) = try? await Net.send(r), let j = try? JSONSerialization.jsonObject(with: d) else { return nil }
        let best = JSON(j)["streamingData"]["adaptiveFormats"].array.filter { ($0["mimeType"].string ?? "").hasPrefix("audio/mp4") && $0["url"].string != nil }.max { ($0["bitrate"].double ?? 0) < ($1["bitrate"].double ?? 0) }
        guard let best, let u = best["url"].string.flatMap(URL.init), let n = best["contentLength"].string.flatMap(Int.init) else { return nil }
        return (u, n)
    }
    static func part(_ u: URL, _ from: Int, _ to: Int) async -> Data? {
        var r = URLRequest(url: u); r.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
        guard let (d, a) = try? await Net.send(r), a?.statusCode == 206, !d.isEmpty else { return nil }
        return d
    }
    /// The first half minute or so as a file, to start playing while the whole song is still being looked up.
    static func clip(_ id: String) async -> URL? {
        guard let q = await quick(id), let d = await part(q.url, 0, min(q.size, 700_000) - 1) else { return nil }
        let f = URL.temporaryDirectory.appending(path: "clip-\(id).m4a")
        return (try? d.write(to: f, options: .atomic)) == nil ? nil : f
    }

    /// The address of a video's sound. YouTube hands out m4a (AAC), which Spotify plays as it is.
    static func sound(_ id: String) async throws -> URL {
        why = "no sound found"
        if let q = await quick(id), await part(q.url, max(0, q.size - 2000), q.size - 1) != nil, await part(q.url, q.size / 2, q.size / 2 + 999) != nil { return q.url }
        try Task.checkCancellation()
        do {
            let s = try await YouTube(videoID: id, methods: [.local]).streams
            if let a = s.filterAudioOnly().filter({ $0.fileExtension == .m4a }).highestAudioBitrateStream() { return a.url }
        } catch is CancellationError { throw CancellationError() } catch { why = "\(error)" }
        if let d = Net.down { throw Friendly(d) }
        throw Friendly("YouTube wouldn't give this song. Try another upload of it. (\(why.prefix(80)))")
    }

    /// In pieces, because YouTube slows down anyone who asks for a whole file at once.
    static func download(_ url: URL, to file: URL, progress: @escaping (Double) -> Void) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let h = try FileHandle(forWritingTo: file)
        defer { try? h.close() }
        var at = 0, total = Int.max, tries = 0
        let step = 1 << 20
        while at < total {
            try Task.checkCancellation()
            var r = URLRequest(url: url)
            r.setValue("bytes=\(at)-\(at + step - 1)", forHTTPHeaderField: "Range")
            do {
                let (d, res) = try await Net.send(r)
                guard let http = res, http.statusCode == 206 || http.statusCode == 200, !d.isEmpty else { throw Friendly("YouTube refused the download. Try again.") }
                try h.write(contentsOf: d)
                at += d.count; tries = 0
                if http.statusCode == 200 { return }
                total = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int($0) } ?? at
                progress(Double(at) / Double(max(total, 1)))
            } catch is CancellationError { throw CancellationError() } catch {
                tries += 1
                if tries > 3 { throw error }
                try await Task.sleep(for: .seconds(tries))
            }
        }
    }
}
