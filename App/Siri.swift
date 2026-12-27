import AppIntents

struct SongEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Song"
    static let defaultQuery = SongQuery()
    let id: String
    let title: String
    let artist: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artist)") }
    init(_ s: Song) { id = s.id; title = s.name; artist = s.artist }
}
struct SongQuery: EntityStringQuery {
    @MainActor func entities(for ids: [String]) async throws -> [SongEntity] { Library.shared.songs.filter { ids.contains($0.id) }.map(SongEntity.init) }
    @MainActor func entities(matching q: String) async throws -> [SongEntity] { Library.shared.songs.filter { "\($0.name) \($0.artist)".localizedStandardContains(q) }.map(SongEntity.init) }
    @MainActor func suggestedEntities() async throws -> [SongEntity] { Library.shared.songs.sorted { $0.added > $1.added }.map(SongEntity.init) }
}
struct PlaySong: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Song"
    @Parameter(title: "Song") var song: SongEntity
    @MainActor func perform() async throws -> some IntentResult {
        guard let s = Library.shared.songs.first(where: { $0.id == song.id }) else { throw Friendly("That song isn't in Grail anymore.") }
        if Player.shared.item?.id != s.id { Player.shared.play(s, in: Library.shared.songs) } else if !Player.shared.playing { Player.shared.toggle() }
        return .result()
    }
}
struct ShuffleSongs: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle My Songs"
    @MainActor func perform() async throws -> some IntentResult {
        let l = Library.shared.songs.shuffled()
        guard let s = l.first(where: { $0.id != Player.shared.item?.id }) else { throw Friendly("There are no songs in Grail yet.") }
        Player.shared.play(s, in: l)
        return .result()
    }
}
struct GrailShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlaySong(), phrases: ["Play \(\.$song) in \(.applicationName)", "Play \(\.$song) on \(.applicationName)", "Play a song in \(.applicationName)"], shortTitle: "Play Song", systemImageName: "play.fill")
        AppShortcut(intent: ShuffleSongs(), phrases: ["Shuffle \(.applicationName)", "Shuffle my songs in \(.applicationName)", "Play \(.applicationName)"], shortTitle: "Shuffle", systemImageName: "shuffle")
    }
}
