import SwiftUI

/// The bass, volume, speed and reverb someone saved to a song. The Mac app shares them through one small hidden file
/// next to the songs, so neither has to touch the songs themselves.
struct Sound: Codable, Equatable {
    var at = 0
    var bass: Double? = nil; var loud: Double? = nil; var speed: Double? = nil; var verb: Double? = nil
    var off: Bool? = nil
    func same(_ o: Sound) -> Bool { func n(_ a: Double?, _ b: Double?) -> Bool { abs((a ?? 0) - (b ?? 0)) < 0.004 }; return n(bass, o.bass) && n(loud, o.loud) && n(speed ?? 0.5, o.speed ?? 0.5) && n(verb, o.verb) }
    var text: String {
        let all: [(kind: Boost, value: Double)] = [(.bass, bass ?? 0), (.volume, loud ?? 0), (.speed, speed ?? 0.5), (.reverb, verb ?? 0)]
        let on = all.filter { abs($0.value - $0.kind.rest) > 0.004 }
        return on.map { $0.kind.rawValue + " " + $0.kind.text($0.value) }.joined(separator: ", ")
    }
}
extension Sound {
    /// What it does to the song's name: one thing goes by its own name, two make it a remix. Same words as the Mac app.
    var word: String {
        let s = speed ?? 0.5, pace = s < 0.496 ? "Slowed" : s > 0.504 ? "Sped up" : "", room = (verb ?? 0) > 0.004 ? "Reverb" : ""
        return pace.isEmpty ? room : room.isEmpty ? pace : "Remix"
    }
    /// The word stands behind the name. The name itself is never changed, and a word is never there twice.
    static func named(_ name: String, _ e: Sound?) -> String {
        guard let w = e?.word, !w.isEmpty else { return name }
        for x in ["Slowed", "Sped up", "Reverb", "Remix"] where name.hasSuffix(" (\(x))") { return x == w ? name : name.dropLast(x.count + 2) + "(Remix)" }
        return name.localizedCaseInsensitiveContains(w) ? name : name + " (\(w))"
    }
}
extension Song { @MainActor var label: String { Sound.named(name, Sounds.shared.of(self)) } }
@MainActor @Observable final class Sounds {
    static let shared = Sounds()
    struct Book: Codable { var v = 1; var songs: [String: Sound] = [:] }
    private(set) var book = Book()
    /// Goes up when the sliders were set by something else than a finger.
    private(set) var turn = 0
    @ObservationIgnored private var usual: Sound?  // the user's own sliders, put back after a song with a saved sound
    @ObservationIgnored private var on: (id: String, at: Int)?
    private static let mine = Library.home.appending(path: "sounds.json")
    init() { if let d = try? Data(contentsOf: Sounds.mine), let b = try? JSONDecoder().decode(Book.self, from: d) { book = b } }

    /// The newest one under any name this song has had.
    func of(_ s: Song) -> Sound? {
        guard !book.songs.isEmpty, let e = Library.trail(s).compactMap({ book.songs[$0] }).max(by: { $0.at < $1.at }), e.off != true else { return nil }
        return e
    }
    static func now() -> Sound {
        func r(_ b: Boost) -> Double { (b.value * 1000).rounded() / 1000 }
        return Sound(bass: r(.bass), loud: r(.volume), speed: r(.speed), verb: r(.reverb))
    }
    private func set(_ s: Sound) { Boost.bass.value = s.bass ?? 0; Boost.volume.value = s.loud ?? 0; Boost.speed.value = s.speed ?? 0.5; Boost.reverb.value = s.verb ?? 0; turn += 1 }
    var usesSaved: Bool { on != nil }

    @ObservationIgnored private var soon: (song: Song, wait: Task<Void, Never>)?
    /// Speed and reverb stay with the song by themselves, a moment after the finger rests.
    func touched() {
        guard let i = Player.shared.item, !i.preview, let s = Library.shared.songs.first(where: { $0.id == i.id }) else { return }
        soon?.wait.cancel()
        soon = (s, Task { [weak self] in try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { self?.settle() } })
    }
    func settle() {
        guard let s = soon?.song else { return }
        soon?.wait.cancel(); soon = nil
        let now = Sounds.now(), base = usual ?? Sound(bass: UserDefaults.standard.double(forKey: "boost"), loud: UserDefaults.standard.double(forKey: "loud"))
        if now.word.isEmpty, now.same(Sound(bass: base.bass, loud: base.loud)) { if of(s) != nil { remove(s) } } else if of(s)?.same(now) != true { save(s) }
    }

    /// Called when a song starts, and when the Mac saved something new.
    func tune(_ id: String?) {
        settle()
        defer { Player.shared.relabel() }
        let e = id.flatMap { i in Library.shared.songs.first { $0.id == i } }.flatMap(of)
        if let e, let id {
            if on?.id == id, on?.at == e.at { return }
            if on == nil { usual = Sounds.now() }
            on = (id, e.at); set(e)
        } else if on != nil {
            on = nil
            if let usual { set(usual) }
            usual = nil
        } else if id != nil, !Sounds.now().word.isEmpty {  // set during a preview: it belongs to no song
            Boost.speed.value = 0.5; Boost.reverb.value = 0; turn += 1
        }
    }
    func save(_ s: Song) {
        var e = Sounds.now(); let old = Library.trail(s).compactMap { book.songs[$0]?.at }.max() ?? 0
        e.at = max(Int(Date().timeIntervalSince1970), old + 1)
        if on == nil { usual = Sound(bass: UserDefaults.standard.double(forKey: "boost"), loud: UserDefaults.standard.double(forKey: "loud"), speed: 0.5, verb: 0) }
        book.songs[Note.mark(s.file)] = e; on = (s.id, e.at); turn += 1
        store(); Player.shared.relabel()
    }
    func remove(_ s: Song) {
        let old = Library.trail(s).compactMap { book.songs[$0]?.at }.max() ?? 0
        book.songs[Note.mark(s.file)] = Sound(at: max(Int(Date().timeIntervalSince1970), old + 1), off: true)
        tune(s.id); store()
    }
    private func store() {
        if book.songs.count > 500 { book.songs = Dictionary(uniqueKeysWithValues: book.songs.sorted { $0.value.at > $1.value.at }.prefix(500).map { ($0.key, $0.value) }) }
        try? JSONEncoder().encode(book).write(to: Sounds.mine, options: .atomic)
        if let f = Library.shared.folder { sync(f) }
    }
    /// The newest of each wins, on both sides.
    func sync(_ folder: URL) {
        let u = folder.appending(path: ".grail-sound.json")
        let theirs = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Book.self, from: $0) }
        var all = book.songs
        for (k, e) in theirs?.songs ?? [:] where e.at > (all[k]?.at ?? 0) { all[k] = e }
        if all != book.songs { book.songs = all; try? JSONEncoder().encode(book).write(to: Sounds.mine, options: .atomic); tune(Player.shared.item?.preview == true ? nil : Player.shared.item?.id) }
        if theirs?.songs != all, !all.isEmpty { try? JSONEncoder().encode(book).write(to: u, options: .atomic) }
    }
}

/// Under every slider: keeps what is set now for this song.
struct SaveSound: View {
    let amounts: [Double]  // only so it redraws while a slider moves
    @State private var player = Player.shared
    @State private var sounds = Sounds.shared
    var body: some View {
        if let i = player.item, !i.preview, let s = Library.shared.songs.first(where: { $0.id == i.id }) {
            let have = sounds.of(s), same = have?.same(Sounds.now()) == true
            HStack(spacing: 8) {
                Button { sounds.save(s) } label: {
                    Label(same ? "Saved to This Song" : have == nil ? "Save to This Song" : "Update Saved Sound", systemImage: same ? "checkmark" : "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 42).background(same ? .white.opacity(0.08) : Color.grape.opacity(0.35), in: .capsule).contentTransition(.symbolEffect(.replace))
                }.disabled(same)
                if have != nil { Button("Remove Saved Sound", systemImage: "trash") { sounds.remove(s) }.labelStyle(.iconOnly).frame(width: 42, height: 42).background(.white.opacity(0.1), in: .circle) }
            }.buttonStyle(.plain).sensoryFeedback(.success, trigger: same) { _, n in n }
        }
    }
}
