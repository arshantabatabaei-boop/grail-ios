import AVFoundation
import Foundation

struct Tags {
    var title = ""
    var artist = ""
    var cover: Data?
    var duration = 0.0
    var note: Note?
}

enum Tagger {
    static func read(_ url: URL) async -> Tags {
        var t = url.pathExtension.lowercased() == "mp3" ? ID3.read(url) : Tags()
        let a = AVURLAsset(url: url)
        if let (d, m) = try? await a.load(.duration, .metadata) {
            t.duration = d.seconds.isFinite ? d.seconds : 0
            for i in m {
                if i.identifier == .iTunesMetadataUserComment, t.note == nil, let c = try? await i.load(.stringValue) { t.note = Note(c) }
                switch i.commonKey {
                case .commonKeyTitle where t.title.isEmpty: t.title = (try? await i.load(.stringValue)) ?? ""
                case .commonKeyArtist where t.artist.isEmpty: t.artist = (try? await i.load(.stringValue)) ?? ""
                case .commonKeyArtwork where t.cover == nil: t.cover = try? await i.load(.dataValue)
                default: break
                }
            }
        }
        return t
    }

    /// A copy of the song with new tags. The sound itself is not touched.
    static func write(_ src: URL, to dst: URL, _ t: Tags) async throws {
        try? FileManager.default.removeItem(at: dst)
        if src.pathExtension.lowercased() == "mp3" { return try ID3.write(src, dst, t) }
        try await export(AVURLAsset(url: src), to: dst, preset: AVAssetExportPresetPassthrough, t)
    }

    static func export(_ asset: AVAsset, to dst: URL, preset: String, _ t: Tags) async throws {
        guard let e = AVAssetExportSession(asset: asset, presetName: preset) else { throw Friendly("This file can't be changed.") }
        func item(_ id: AVMetadataIdentifier, _ v: NSCopying & NSObjectProtocol, _ type: String? = nil) -> AVMetadataItem {
            let i = AVMutableMetadataItem()
            i.identifier = id; i.value = v; i.dataType = type; i.extendedLanguageTag = "und"
            return i
        }
        // Album = title, so Spotify never groups unrelated songs under one shared cover.
        e.metadata = [item(.iTunesMetadataSongName, t.title as NSString), item(.iTunesMetadataArtist, t.artist as NSString), item(.iTunesMetadataAlbum, t.title as NSString)]
            + (t.note.map { [item(.iTunesMetadataUserComment, $0.text as NSString)] } ?? [])
            + (t.cover.map { [item(.iTunesMetadataCoverArt, $0 as NSData, kCMMetadataBaseDataType_JPEG as String)] } ?? [])
        e.outputURL = dst
        e.outputFileType = .m4a
        await e.export()
        if e.status != .completed { throw e.error ?? Friendly("The song couldn't be saved.") }
    }

    /// Keep only these parts, joined together.
    static func cut(_ src: URL, to dst: URL, keep: [ClosedRange<Double>], _ t: Tags) async throws {
        let a = AVURLAsset(url: src), c = AVMutableComposition()
        guard let from = try await a.loadTracks(withMediaType: .audio).first, let to = c.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Friendly("This file can't be cut.") }
        for r in keep {
            let s = CMTime(seconds: r.lowerBound, preferredTimescale: 44100), e = CMTime(seconds: r.upperBound, preferredTimescale: 44100)
            try to.insertTimeRange(CMTimeRange(start: s, end: e), of: from, at: c.duration)
        }
        try? FileManager.default.removeItem(at: dst)
        try await export(c, to: dst, preset: AVAssetExportPresetAppleM4A, t)
    }
}

/// Just enough ID3 to read and replace title, artist, album and cover in an MP3, keeping every other tag.
enum ID3 {
    static func frames(_ d: Data) -> (list: [(String, Data)], end: Int, version: UInt8) {
        let b = [UInt8](d)
        guard b.count > 10, b[0] == 0x49, b[1] == 0x44, b[2] == 0x33 else { return ([], 0, 3) }
        let v = b[3], end = 10 + (Int(b[6]) << 21 | Int(b[7]) << 14 | Int(b[8]) << 7 | Int(b[9]))
        var out: [(String, Data)] = [], i = 10
        guard v == 3 || v == 4, b[5] & 0x80 == 0 else { return ([], end, v) }  // very old or scrambled tags are replaced
        if b[5] & 0x40 != 0, b.count > 14 { i += v == 4 ? (Int(b[10]) << 21 | Int(b[11]) << 14 | Int(b[12]) << 7 | Int(b[13])) : 4 + (Int(b[10]) << 24 | Int(b[11]) << 16 | Int(b[12]) << 8 | Int(b[13])) }
        while i + 10 <= min(end, b.count), b[i] != 0 {
            let id = String(decoding: b[i..<i + 4], as: UTF8.self), s = b[(i + 4)..<(i + 8)].map(Int.init)
            let n = v == 4 ? s[0] << 21 | s[1] << 14 | s[2] << 7 | s[3] : s[0] << 24 | s[1] << 16 | s[2] << 8 | s[3]
            guard n >= 0, i + 10 + n <= b.count else { break }
            if b[i + 9] == 0 { out.append((id, Data(b[(i + 10)..<(i + 10 + n)]))) }
            i += 10 + n
        }
        return (out, end, v)
    }
    static func header(_ url: URL) -> Data {
        guard let h = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? h.close() }
        guard let a = try? h.read(upToCount: 10), a.count == 10, a[0] == 0x49, a[1] == 0x44 else { return Data() }
        let n = Int(a[6]) << 21 | Int(a[7]) << 14 | Int(a[8]) << 7 | Int(a[9])
        return a + ((try? h.read(upToCount: n)) ?? Data())
    }
    static func text(_ d: Data) -> String {
        guard let e = d.first else { return "" }
        let r = d.dropFirst()
        let s = e == 1 ? String(data: r, encoding: .utf16) : e == 2 ? String(data: r, encoding: .utf16BigEndian) : e == 3 ? String(data: r, encoding: .utf8) : String(data: r, encoding: .isoLatin1)
        return (s ?? "").components(separatedBy: "\0")[0]
    }
    static func picture(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 12, let m = b[1...].firstIndex(of: 0) else { return nil }
        var i = m + 2
        if b[0] == 1 || b[0] == 2 { while i + 1 < b.count, b[i] != 0 || b[i + 1] != 0 { i += 2 }; i += 2 }
        else { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        return i < b.count ? Data(b[i...]) : nil
    }
    /// Grail's own note, in a frame named GRAIL.
    static func own(_ d: Data) -> Note? {
        guard let e = d.first else { return nil }
        let r = d.dropFirst(), s = e == 1 ? String(data: r, encoding: .utf16) : e == 2 ? String(data: r, encoding: .utf16BigEndian) : e == 3 ? String(data: r, encoding: .utf8) : String(data: r, encoding: .isoLatin1)
        let p = (s ?? "").components(separatedBy: "\0")
        return p.count > 1 && p[0] == "GRAIL" ? Note(p[1].trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))) : nil
    }
    static func read(_ url: URL) -> Tags {
        var t = Tags()
        for (id, d) in frames(header(url)).list {
            if id == "TIT2" { t.title = text(d) } else if id == "TPE1" { t.artist = text(d) } else if id == "APIC", t.cover == nil { t.cover = picture(d) }
            else if id == "TXXX", let n = own(d) { t.note = n }
        }
        return t
    }
    static func write(_ src: URL, _ dst: URL, _ t: Tags) throws {
        let old = frames(header(src))
        func words(_ s: String) -> Data { Data([1, 0xFF, 0xFE]) + s.data(using: .utf16LittleEndian)! }
        var list = old.version == 3 ? old.list.filter { !["TIT2", "TPE1", "TALB", "APIC"].contains($0.0) && !($0.0 == "TXXX" && own($0.1) != nil) } : []
        list += [("TIT2", words(t.title)), ("TPE1", words(t.artist)), ("TALB", words(t.title))]
        if let n = t.note { list.append(("TXXX", Data([0]) + Data("GRAIL\0\(n.text)".utf8))) }
        if let c = t.cover { list.append(("APIC", Data([0]) + Data((c.first == 0x89 ? "image/png" : "image/jpeg").utf8) + Data([0, 3, 0]) + c)) }
        var body = Data()
        for (id, d) in list {
            let n = d.count
            body += Data(id.utf8) + Data([UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255), 0, 0]) + d
        }
        let n = body.count
        let head = Data([0x49, 0x44, 0x33, 3, 0, 0, UInt8(n >> 21 & 127), UInt8(n >> 14 & 127), UInt8(n >> 7 & 127), UInt8(n & 127)])
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let i = try FileHandle(forReadingFrom: src), o = try FileHandle(forWritingTo: dst)
        defer { try? i.close(); try? o.close() }
        try o.write(contentsOf: head + body)
        try i.seek(toOffset: UInt64(old.end))
        while let d = try i.read(upToCount: 1 << 20), !d.isEmpty { try o.write(contentsOf: d) }
    }
}
