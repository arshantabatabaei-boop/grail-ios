import SwiftUI

struct FindView: View {
    @State private var query = ""
    @State private var scope = 0
    @State private var videos: [Video] = []
    @State private var lists: [Playlist] = []
    @State private var busy = false
    @State private var error: String?
    @State private var you = ForYou.shared
    private struct Ask: Equatable { let q: String; let scope: Int }
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    if !you.videos.isEmpty {
                        Section { ForEach(you.videos) { VideoRow(video: $0) }.listRowBackground(Color.clear) } header: { Text("For You").font(.title3.bold()).foregroundStyle(.white).textCase(nil) }
                    }
                } else if scope == 0 { ForEach(videos) { VideoRow(video: $0) }.listRowBackground(Color.clear) }
                else {
                    ForEach(lists) { p in
                        NavigationLink(value: p) {
                            HStack(spacing: 12) {
                                Picture(url: p.thumb, px: 260).frame(width: 96, height: 54).clipShape(.rect(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) { Text(p.title).lineLimit(2); Text([p.by, p.count].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }.listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .background { Backdrop(url: Player.shared.item?.preview == true ? nil : Player.shared.item?.cover, dim: 0.55) }
            .overlay {
                if busy, scope == 0 ? videos.isEmpty : lists.isEmpty { ProgressView() }
                else if let error { ContentUnavailableView { Label("Can't Search", systemImage: "wifi.exclamationmark") } description: { Text(error) } actions: { Button("Try Again", systemImage: "arrow.clockwise") { Task { await search() } }; if Net.down != nil { SettingsButton() } } }
                else if query.isEmpty, !you.videos.isEmpty { EmptyView() }
                else if query.isEmpty, you.busy { ProgressView() }
                else if query.isEmpty {
                    ContentUnavailableView { Label("Find a Song", systemImage: "magnifyingglass") } description: { Text(you.error ?? "Search YouTube, or paste a link to a song or playlist.") }
                        actions: { PasteButton(payloadType: String.self) { s in if let t = s.first { Task { @MainActor in query = t } } } }
                } else if !busy, scope == 0 ? videos.isEmpty : lists.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("YouTube")
            .searchable(text: $query, prompt: "Songs, playlists or a link")
            .searchScopes($scope, activation: .onSearchPresentation) { Text("Songs").tag(0); Text("Playlists").tag(1) }
            .autocorrectionDisabled()
            .navigationDestination(for: Playlist.self) { PlaylistView(list: $0) }
            .task(id: Ask(q: query, scope: scope)) { await search() }
            .onChange(of: you.asked, initial: true) { _, a in if let a { query = a; you.asked = nil } }
            .task { await you.load() }
            .refreshable { if query.isEmpty { await you.load(again: true) } else { await search() } }
            #if DEBUG
            .task { if UserDefaults.standard.string(forKey: "check") == "search" { query = "Drake" } }
            #endif
        }
    }
    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        error = nil
        if q.isEmpty { videos = []; lists = []; busy = false; return }
        busy = true
        do {
            try await Task.sleep(for: .milliseconds(350))
            switch Tube.link(q) {
            case .video(let id): videos = [try await Tube.info(id)]; scope = 0
            case .list(let id): lists = [Playlist(id: id, title: "Playlist from your link", by: "", count: "", thumb: nil)]; scope = 1
            case nil: if scope == 0 { let r = try await Tube.search(q); try Task.checkCancellation(); videos = r } else { let r = try await Tube.playlists(q); try Task.checkCancellation(); lists = r }
            }
            busy = false
        } catch { if !Task.isCancelled { self.error = error.localizedDescription; videos = []; lists = []; busy = false } }
    }
}

struct VideoRow: View {
    let video: Video
    @State private var lib = Library.shared
    @State private var player = Player.shared
    var body: some View {
        let on = player.item?.id == video.id, job = lib.jobs.first { $0.id == video.id }
        HStack(spacing: 12) {
            Button { player.preview(video) } label: {
                HStack(spacing: 12) {
                    Picture(url: video.thumb, px: 260).frame(width: 96, height: 54).clipShape(.rect(cornerRadius: 7, style: .continuous))
                        .overlay { if on { ZStack { Color.black.opacity(0.5); if player.loading { ProgressView().tint(.white) } else { Image(systemName: player.playing ? "pause.fill" : "play.fill").foregroundStyle(.white) } }.clipShape(.rect(cornerRadius: 7, style: .continuous)) } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title).lineLimit(2).font(.callout)
                        Text([video.channel, video.length].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Plays a preview")
            Group {
                if let job, job.error == nil { ProgressView(value: job.step == "Downloading" ? job.progress : nil).progressViewStyle(.circular) }
                else if lib.done.contains(video.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel("Added") }
                else { Button("Add", systemImage: job == nil ? "plus.circle" : "arrow.clockwise.circle") { lib.add([video]) }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            }.font(.title2).frame(width: 40, height: 44)
        }
        .sensoryFeedback(.success, trigger: lib.done.contains(video.id)) { _, n in n }
    }
}

struct PlaylistView: View {
    let list: Playlist
    @State private var songs: [Video] = []
    @State private var state = "load"
    @State private var error = ""
    @State private var ask = false
    var body: some View {
        List { ForEach(songs) { VideoRow(video: $0) }.listRowBackground(Color.clear) }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.night.ignoresSafeArea())
            .overlay {
                if state == "load" { ProgressView() }
                else if songs.isEmpty { ContentUnavailableView("Can't Open Playlist", systemImage: "music.note.list", description: Text(error.isEmpty ? "It may be private or empty." : error)) }
            }
            .navigationTitle(list.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Add All", systemImage: "plus") { ask = true }.disabled(songs.isEmpty) }
            .confirmationDialog("Add \(songs.count) songs?", isPresented: $ask, titleVisibility: .visible) { Button("Add All") { Library.shared.add(songs) } }
            .task { do { songs = try await Tube.songs(in: list.id) } catch { self.error = error.localizedDescription }; state = "" }
    }
}
