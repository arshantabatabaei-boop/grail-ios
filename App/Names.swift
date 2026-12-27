import Foundation

/// A small wrapper so patterns read like patterns.
struct RX {
    let re: NSRegularExpression
    init(_ p: String, caseless: Bool = true) { re = try! NSRegularExpression(pattern: p, options: caseless ? [.caseInsensitive] : []) }
    func first(_ s: String) -> [String?]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
    func start(_ s: String) -> String.Index? {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range, in: s)?.lowerBound }
    }
    func has(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    func sub(_ s: String, _ f: ([String?]) -> String) -> String {
        var out = "", at = s.startIndex
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out += s[at..<r.lowerBound] + f((0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } })
            at = r.upperBound
        }
        return out + s[at...]
    }
    func split(_ s: String) -> [String] {
        var out: [String] = [], at = s.startIndex
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out.append(String(s[at..<r.lowerBound])); at = r.upperBound
        }
        return out + [String(s[at...])]
    }
}

extension String {
    func trim(_ chars: String) -> String { trimmingCharacters(in: CharacterSet(charactersIn: chars)) }
    var squeezed: String { RX("\\s+").sub(self) { _ in " " }.trimmingCharacters(in: .whitespaces) }
    var shouted: Bool { let l = filter(\.isLetter); return !l.isEmpty && l.allSatisfy { !$0.isLowercase } && l.contains(where: \.isUppercase) }
    var whispered: Bool { let l = filter(\.isLetter); return !l.isEmpty && l.allSatisfy { !$0.isUppercase } && l.contains(where: \.isLowercase) }
}

/// How alike two strings are, 0 to 1 (Ratcliff and Obershelp, as in Python's difflib).
func ratio(_ x: String, _ y: String) -> Double {
    let a = Array(x), b = Array(y)
    guard !a.isEmpty || !b.isEmpty else { return 1 }
    func same(_ al: Int, _ ah: Int, _ bl: Int, _ bh: Int) -> Int {
        guard al < ah, bl < bh else { return 0 }
        var best = (0, 0, 0), run = [Int](repeating: 0, count: bh - bl + 1)
        for i in al..<ah {
            var next = [Int](repeating: 0, count: bh - bl + 1)
            for j in bl..<bh where a[i] == b[j] {
                let k = run[j - bl] + 1
                next[j - bl + 1] = k
                if k > best.2 { best = (i - k + 1, j - k + 1, k) }
            }
            run = next
        }
        guard best.2 > 0 else { return 0 }
        return best.2 + same(al, best.0, bl, best.1) + same(best.0 + best.2, ah, best.1 + best.2, bh)
    }
    return 2 * Double(same(0, a.count, 0, b.count)) / Double(a.count + b.count)
}

/// Finds a song's real name. A YouTube title is only a hint: Apple Music and Deezer decide,
/// and for leaks they have never heard of, how other channels name the same song.
enum Names {
    static func key(_ s: String) -> String { RX("[^\\w$]+").sub(s.lowercased()) { _ in " " }.trimmingCharacters(in: .whitespaces) }

    static let look: [String: String] = {
        var d: [String: String] = [:]
        for (full, nicks) in NICK { d[key(full)] = full; for n in nicks { d[key(n)] = full } }
        return d
    }()
    static let sep = RX("(?:\\s*,\\s*|\\s*&\\s*|\\s*\\+\\s*|\\s+x\\s+|\\s+(?:and|with|vs\\.?)\\s+|\\s*\\(?\\b(?:feat|ft|featuring)\\b\\.?\\s*)")

    static func oneTypo(_ x: String, _ y: String) -> Bool {
        var a = Array(x), b = Array(y)
        if a.count == b.count {
            let d = a.indices.filter { a[$0] != b[$0] }
            return d.count == 1 || (d.count == 2 && d[1] == d[0] + 1 && a[d[0]] == b[d[1]] && a[d[1]] == b[d[0]])
        }
        if a.count > b.count { swap(&a, &b) }
        guard b.count - a.count == 1 else { return false }
        return b.indices.contains { i in Array(b[..<i]) + Array(b[(i + 1)...]) == a }
    }

    static func known(_ name: String) -> String? {
        let k = key(name)
        if let f = look[k] { return f }
        // Short names are too close to other real artists (Drakeo is not Drake), so only long ones get typo help.
        guard k.count >= 8 else { return nil }
        return look.first { $0.key.count >= 8 && oneTypo(k, $0.key) }?.value
    }

    static func people(_ text: String) -> [String] {
        var s = text.trim(" ()[]-,")
        if s.isEmpty { return [] }
        if let f = known(s) { return [f] }
        var kept: [String: String] = [:]
        for (full, _) in NICK where full.contains(",") {  // "Tyler, The Creator" is one person
            s = RX(NSRegularExpression.escapedPattern(for: full)).sub(s) { _ in let k = "\u{1}\(kept.count)\u{1}"; kept[k] = full; return k }
        }
        var out: [String] = []
        for p in sep.split(s) {
            let t = p.trimmingCharacters(in: .whitespaces), n = kept[t] ?? t.trim(" ()[]"), f = known(n) ?? n
            if !f.isEmpty, !out.contains(f) { out.append(f) }
        }
        return out
    }

    static func allKnown(_ s: String) -> Bool {
        let p = sep.split(RX("[\\(\\[].*?[\\)\\]]").sub(s) { _ in "" }).map { $0.trim(" ()") }.filter { !$0.isEmpty }
        return !p.isEmpty && p.allSatisfy { known($0) != nil }
    }

    static func plain(_ s: String) -> String {
        let f = s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
        return RX("[^\\w\\s$]").sub(RX("['’`]").sub(f) { _ in "" }) { _ in " " }.squeezed
    }

    static func same(_ x: String, _ y: String) -> Double {
        let a = plain(x), b = plain(y)
        if a.isEmpty || b.isEmpty { return 0 }
        let num = { (s: String) in s.split(whereSeparator: { !$0.isNumber }).map(String.init) }
        return num(a) == num(b) ? ratio(a, b) : 0  // Part 1 is not Part 2
    }
    static func has(_ who: [String], _ name: String) -> Bool { who.contains { plain($0) == plain(name) || same(name, $0) > 0.9 } }

    // MARK: taking a title apart

    struct Song {
        var base = "", main: [String] = [], guests: [String] = [], how = "feat.", version: [String] = [], odd: [String] = [], keepOdd = false, src = ""
        var title: String {
            var t = base
            if !guests.isEmpty { t += " \(how) " + (guests.count > 1 ? guests.dropLast().joined(separator: ", ") + " & " + guests.last! : guests[0]) }
            for v in (keepOdd ? odd : []) + version { t += " (\(v))" }
            return t
        }
        var artist: String { main.joined(separator: ", ") }
        var kind: Set<String> {
            let v = version.joined(separator: " ")
            return Set(["remix", "live", "instrumental", "acoustic", "cover", "demo", "mashup"].filter { RX("\\b\($0)\\b").has(v) })
        }
    }

    static let feat = "(?:feat|ft|featuring)\\b\\.?"
    static let bracket = RX("\\s*[\\(\\[\\{【]([^\\(\\)\\[\\]\\{\\}【】]*)[\\)\\]\\}】]")
    static let version = RX("\\b(slowed|sped|speed|nightcore|reverb|remix|live|acoustic|instrumental|acapella|a cappella|demo|extended|edit|mix|mashup|version|ver|chopped|choppednotslopped|bass boosted|8d|outros?|intro|interlude|reprise|pt|part|vol|v\\d+|og|alt|alternate|cover|combined|rework|flip|clean)\\b")
    static let noise = RX("\\b(official|lyrics?|visuali[sz]er|audio|video|hq|hd|4k|cdq|explicit|unreleased|leak(?:ed)?|snippet|full|new|prod|produced|exclusive|free|download|rare|grail|song|music|remaster(?:ed)?|\\d{4})\\b")
    static let small: Set<String> = ["a", "an", "and", "as", "at", "but", "by", "for", "from", "in", "n", "nor", "of", "on", "or", "the", "to", "vs", "with"]

    static func headline(_ s: String) -> String {
        let w = s.lowercased().components(separatedBy: " ")
        return w.enumerated().map { i, x in
            if i > 0, i < w.count - 1, small.contains(x) { return x }
            guard let k = x.firstIndex(where: \.isLetter) else { return x }
            return x[..<k] + x[k].uppercased() + x[x.index(after: k)...]
        }.joined(separator: " ")
    }

    static func short(_ v: String) -> String {
        guard let m = RX("^(?:\\w+\\s+)?(slowed|sped up)\\b").first(v), let w = m[1] else { return v }
        return w.lowercased() + (RX("reverb").has(v) ? " + reverb" : "")
    }

    static func read(_ raw: String, _ artist: String = "") -> Song {
        var g = Song()
        g.main = people(artist)
        func guests(_ t: String, _ how: String) {
            if g.guests.isEmpty { g.how = how }
            for p in people(t) where !has(g.guests, p) { g.guests.append(p) }
        }
        var title = raw
        while true {
            let new = bracket.sub(title) { m in
                let t = (m[1] ?? "").trimmingCharacters(in: .whitespaces)
                if let f = RX("^(\(feat)|with\\b|w/)\\s*(.+)").first(t) {
                    guests(f[2] ?? "", (f[1] ?? "").lowercased().hasPrefix("w") ? "with" : "feat.")
                } else if version.has(t) {
                    let v = RX("\\b(unreleased|leak(ed)?|official|audio|video|hq|hd|lyrics?)\\b").sub(t) { _ in "" }.squeezed.trim(" -,|")
                    if !v.isEmpty { g.version.append(short(v)) }
                } else if !t.isEmpty, !noise.has(t) { g.odd.append(t) }
                return " "
            }
            if new == title { break }
            title = new
        }
        title = RX("\\s+[|•]\\s+|\\s*//\\s*").split(title)[0]
        let tail = RX("\\s(?:\(feat)|w/)\\s*(.+)$")
        if let f = tail.first(title), let at = tail.start(title) {
            guests(RX("\\s+[-–—]\\s+").split(f[1] ?? "")[0], (f[0] ?? "").trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("w/") ? "with" : "feat.")
            title = String(title[..<at])
        }
        title = RX("\\s+(?:official\\s+(?:music\\s+)?(?:audio|video)|lyrics?\\s+video|unreleased|leaked|leak|prod\\.?\\s+(?:by\\s+)?.+)$").sub(title) { _ in "" }
        let ver = RX("\\s[-–—]\\s+((?:\\w+\\s+){0,3}(?:remix|slowed.*|sped up.*|live.*|version|edit))$|\\s((?:slowed|sped up)(?:\\s*[+&,]?\\s*(?:and\\s+)?reverb)?)$")
        if let v = ver.first(title), let at = ver.start(title) {
            g.version.append(short((v[1] ?? v[2] ?? "").trimmingCharacters(in: .whitespaces)))
            title = String(title[..<at])
        }
        let b = title.squeezed.trim(" -–—|·\"“”")
        g.base = b.isEmpty ? title.squeezed : b
        let af = RX("\\s\(feat)\\s*(.+)$")
        if let f = af.first(artist), let at = af.start(artist) {
            g.main = people(String(artist[..<at])); guests(f[1] ?? "", "feat.")
        }
        g.guests = g.guests.filter { !has(g.main, $0) }
        return g
    }

    /// Title and artist from a YouTube title, before anything is looked up.
    static func split(_ raw: String, channel: String = "") -> (title: String, artist: String) {
        var title = raw.squeezed, artist = channel.replacingOccurrences(of: " - Topic", with: "").replacingOccurrences(of: "VEVO", with: "")
        let dash = RX("^(.+?)\\s+[-–—|]\\s+(.+)$").first(title) ?? RX("^(.+?)\\s*[-–—]\\s+(.+)$").first(title)
        if let m = dash, let a = m[1], let t = m[2], a.split(separator: " ").count <= 9 { (title, artist) = (t, a) }
        else if let m = RX("^(.+?)\\s+[\"“](.+?)[\"”]\\s*(.*)$").first(title), let a = m[1], let t = m[2] { (title, artist) = ("\(t) \(m[3] ?? "")", a) }
        else if let g = unglue(title, "") { (title, artist) = g }  // "Drake-SOD"
        else if let f = NICK.first(where: { $0.0.contains(" ") && title.lowercased().hasPrefix($0.0.lowercased() + " ") && title.count > $0.0.count + 2 }) {
            artist = f.0; title = String(title.dropFirst(f.0.count)).trim(" -:|")
        }
        if allKnown(title), !allKnown(artist) {  // "Song - Artist" written backwards
            (title, artist) = (artist, RX("[\\(\\[].*?[\\)\\]]").sub(title) { _ in "" }.squeezed)
        }
        return (title, artist)
    }

    // MARK: looking it up

    static func catalogs(_ q: String) async -> [Song] {
        async let apple = Net.json("https://itunes.apple.com/search", ["term": q, "entity": "song", "limit": "15"])
        async let deezer = Net.json("https://api.deezer.com/search", ["q": q, "limit": "15"])
        var out: [Song] = []
        for x in (try? await apple)?["results"].array ?? [] {
            if let t = x["trackName"].string, let a = x["artistName"].string { var s = read(t, a); s.src = "apple"; out.append(s) }
        }
        for x in (try? await deezer)?["data"].array ?? [] {
            if let t = x["title"].string, let a = x["artist"]["name"].string { var s = read(t, a); s.src = "deezer"; out.append(s) }
        }
        return out
    }

    static func matches(_ g: Song, _ found: [Song]) -> [Song] {
        let who = g.main + g.guests
        var out: [(Double, Int, Song)] = []
        for (n, c) in found.enumerated() {
            var t = same(g.base, c.base)
            for o in g.odd.isEmpty ? [""] : g.odd { t = max(t, same("\(g.base) \(o)", ([c.base] + c.odd).joined(separator: " "))) }
            let shared = who.filter { has(c.main + c.guests, $0) }.count
            if t < 0.86 || shared == 0 || c.kind != g.kind { continue }
            out.append((t + 0.1 * Double(shared) + (has(c.main, who[0]) ? 0.1 : 0), n, c))
        }
        return out.sorted { ($0.0, -$0.1) > ($1.0, -$1.1) }.map(\.2)
    }

    /// What other channels agree on: the spelling, the extra words and who is a guest.
    static func vote(_ g: inout Song, _ uploads: [(String, String)]) -> Bool {
        var seen: [Song] = [], channels = Set<String>(), said: [String: String] = [:]
        let words = plain(g.base).split(separator: " ").map { w in w.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "['’`]?") }
        let phrase = RX("(?<!\\w)" + words.joined(separator: "[\\W_]+") + "(?!\\w)")
        for (title, channel) in uploads {
            let text = plain("\(title) \(channel)")
            guard g.main.contains(where: { text.contains(plain($0)) }) else { continue }
            if said[channel] == nil, let m = phrase.first(title)?[0] { said[channel] = m.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "`", with: "'") }
            let m = RX("^(.+?)\\s+[-–—]\\s+(.+)$").first(title)
            let u = m != nil ? read(m![2]!, m![1]!) : read(title)
            if channels.contains(channel) || same(u.base, g.base) < 0.86 || u.kind != g.kind { continue }
            channels.insert(channel); seen.append(u)
        }
        if said.count >= 2 {
            let low = Dictionary(grouping: said.values, by: { $0.lowercased() })
            // An apostrophe is something people leave out, never add by mistake.
            let best = low.max { a, b in (a.key.contains("'") ? 1 : 0, a.value.count, a.key) < (b.key.contains("'") ? 1 : 0, b.value.count, b.key) }!
            let caps = Dictionary(grouping: best.value, by: { $0 })
            g.base = caps.max { a, b in
                (a.value.count, a.key.shouted ? 0 : 1, a.key.filter(\.isUppercase).count) < (b.value.count, b.key.shouted ? 0 : 1, b.key.filter(\.isUppercase).count)
            }!.key
        }
        let n = seen.count
        if n < 3 { return false }
        g.odd = g.odd.filter { o in seen.filter { has($0.odd, o) }.count * 2 > n }
        for p in Array(g.main.dropFirst()) + seen.flatMap(\.guests) where !has([g.main[0]], p) {
            let guest = seen.filter { has($0.guests, p) }.count, front = seen.filter { has($0.main, p) }.count
            if guest >= 2, guest > front, has(g.main, p) || Double(guest) >= Double(n) * 0.4 {
                g.main.removeAll { has([$0], p) }
                if !has(g.guests, p) { g.guests.append(p); g.how = seen.first { has($0.guests, p) }?.how ?? "feat." }
            }
        }
        return true
    }

    /// Channels that post other people's songs. Their name is never the artist.
    static let leaker = RX("\\b(unreleased|leaks?|leaked|leaker|leakz|grails?|snippets?|archives?|vault|lyrics?|hub|got the|type beats?|beats|slowed|reverb|nightcore|audios?|uploads?|uploader|fan ?page|songs?|music|tv|channel|exclusives?|hip.?hop|rap|playlists?|daily|world|unofficial)\\b")
    static let glued = RX("^\\s*([^-–—]+?)\\s*[-–—]\\s*(.+?)\\s*$")

    /// "Drake-SOD" is SOD by Drake, however little space there is around the dash. nil when there is nothing to split.
    static func unglue(_ title: String, _ artist: String) -> (String, String)? {
        guard glued.has(bracket.sub(title) { _ in " " }), let m = glued.first(title), let left = m[1], let right = m[2] else { return nil }
        let sure = !artist.isEmpty && allKnown(artist)
        if allKnown(left), !sure || has(people(artist), people(left)[0]) { return (right, left) }
        if allKnown(right), !sure { return (left, bracket.sub(right) { _ in "" }) }
        return nil
    }
    private static let nicks = look.keys.filter { $0.count > 3 }.sorted { ($0.count, $1) > ($1.count, $0) }
    private static func word(_ n: String) -> RX { RX("(?<!\\w)" + NSRegularExpression.escapedPattern(for: n) + "(?!\\w)") }
    /// The artists we know that are named in a text, longest names first.
    static func spotted(_ text: String) -> [String] {
        let k = key(text)
        var out: [String] = []
        for n in nicks where k.contains(n) && word(n).has(k) && !out.contains(look[n]!) { out.append(look[n]!) }
        return out
    }
    static func isArtist(_ name: String) async -> Bool {
        guard let d = try? await Net.json("https://api.deezer.com/search/artist", ["q": name, "limit": "5"]) else { return false }
        return d["data"].array.contains { plain($0["name"].string ?? "") == plain(name) && ($0["nb_fan"].double ?? 0) >= 300 }
    }
    /// Who really made it, when the artist came from the channel's name. The artist is empty if nobody knows.
    static func rightful(_ title: String, _ artist: String, _ uploads: ((String) async throws -> [(String, String)])?) async -> (String, String) {
        if let g = unglue(title, artist) { return g }
        if artist.isEmpty || allKnown(artist) { return (title, artist) }
        if allKnown(title) { return (artist, title) }  // "SOD - Drake"
        let leaks = leaker.has(artist)
        if let m = glued.first(title), let l = m[1], let r = m[2], l.count > 2 {
            var free = leaks
            if !free { free = !(await isArtist(artist)) }
            if free, await isArtist(l) { return (r, l) }
        }
        if !leaks { return (title, artist) }
        if await isArtist(artist) { return (title, artist) }
        let who = spotted(title)
        if !who.isEmpty {  // "SOD Drake unreleased"
            var rest = key(title)
            for n in look.keys.filter({ who.contains(look[$0]!) }).sorted(by: { $0.count > $1.count }) { rest = word(n).sub(rest) { _ in " " } }
            let keep = Set(rest.split(separator: " ").map(String.init)), whole = RX("^(?:" + noise.re.pattern + ")$")
            let left = title.split(whereSeparator: \.isWhitespace).map(String.init).filter { keep.contains(key($0)) && !whole.has($0.trim("()[]")) }
            if !left.isEmpty { return (left.joined(separator: " ").trim(" -–—|()[]"), who.prefix(2).joined(separator: ", ")) }
        }
        if let a = spotted(artist).first { return (title, a) }  // "Gunna Leaks"
        let base = read(title).base
        var said: [String: Int] = [:]
        if let uploads, let u = try? await uploads(base) {
            for (t, c) in u where plain(t).contains(plain(base)) { for a in Set(spotted("\(t) \(c)")) { said[a, default: 0] += 1 } }
        }
        let top = said.max { ($0.value, $1.key) < ($1.value, $0.key) }
        return (title, (top?.value ?? 0) >= 2 ? top!.key : "")
    }

    static func real(_ title: String, _ artist: String, raw: String, uploads: ((String) async throws -> [(String, String)])? = nil) async -> (title: String, artist: String, sure: Bool) {
        var g = read(title, artist)
        if g.main.isEmpty || g.base.split(separator: " ").count > 10 {
            guard let u = unglue(title, artist) else { return (g.title, g.artist, false) }
            g = read(u.0, u.1)
        }
        var found = matches(g, await catalogs("\(g.main.prefix(2).joined(separator: " ")) \(g.base)"))
        if found.isEmpty, g.main.count > 1 { found = matches(g, await catalogs("\(g.main[0]) \(g.base)")) }
        if found.isEmpty {
            let (t, a) = await rightful(title, artist, uploads)
            if (t, a) != (title, artist) {
                g = read(t, a)
                if g.main.isEmpty { return (g.title, g.artist, false) }
                found = matches(g, await catalogs("\(g.main.prefix(2).joined(separator: " ")) \(g.base)"))
            }
        }
        if let s = found.first(where: { $0.src == "apple" }) ?? found.first {
            let all = g.main + g.guests
            g.base = s.base
            if has(s.main + s.guests, all[0]) {
                let extra = all.filter { !has(s.main + s.guests, $0) }
                // Someone the official song doesn't have is what makes this leak special, so they are its guest.
                // Deezer lists only the first artist, so there a missing name proves nothing.
                let told = s.src == "apple" ? [] : extra.filter { has(g.main, $0) }
                if !s.guests.isEmpty { g.how = s.how }
                let front = s.main + told
                if front.count != g.main.count || !g.main.allSatisfy({ has(front, $0) }) { g.main = front }
                g.guests = s.guests + extra.filter { !has(told, $0) }
            }
            return (g.title, g.artist, true)
        }
        if let uploads, let u = try? await uploads("\(g.main.prefix(2).joined(separator: " ")) \(g.base)") { g.keepOdd = vote(&g, u) }
        if raw.shouted || raw.whispered, g.base.shouted || g.base.whispered { g.base = headline(g.base) }
        let rest = g.base.split(separator: " ").dropFirst()
        if rest.count > 1, g.base.first!.isUppercase, rest.allSatisfy({ String($0).whispered }) { g.base = headline(g.base) }
        return (g.title, g.artist, false)
    }
}
