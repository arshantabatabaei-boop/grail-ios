import SwiftUI

struct SongsView: View {
    @Binding var tab: Int
    @State private var lib = Library.shared
    @State private var player = Player.shared
    @State private var query = ""
    @State private var edit: Song?
    @State private var kill: Song?
    @State private var clean = false
    @State private var pick = false
    @AppStorage("sort") private var sort = "title"

    private var shown: [Song] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let l = q.isEmpty ? lib.songs : lib.songs.filter { "\($0.label) \($0.artist)".localizedStandardContains(q) }
        return l.sorted { a, b in
            if a.atBottom != b.atBottom { return b.atBottom }
            if sort == "added" { return a.added > b.added }
            let x = sort == "artist" ? (a.artist, b.artist) : (a.name, b.name)
            let o = x.0.localizedStandardCompare(x.1)
            return o == .orderedSame ? a.name.localizedStandardCompare(b.name) == .orderedAscending : o == .orderedAscending
        }
    }
    var body: some View {
        let list = shown
        NavigationStack {
            List {
                adding
                buttons(list)
                songs(list)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .background { Backdrop() }
            .overlay { empty(list) }
            .navigationTitle("Songs")
            .searchable(text: $query, prompt: "Your songs")
            .sensoryFeedback(.success, trigger: player.queue.count) { a, b in b > a }
            .refreshable { await lib.scan() }
            .toolbar { menu }
            .sheet(item: $edit) { EditView(song: $0) }
            .sheet(isPresented: $clean) { CleanView() }
            .folderPicker($pick)
            .confirmationDialog("Delete Song?", isPresented: Binding(get: { kill != nil }, set: { if !$0 { kill = nil } }), titleVisibility: .visible, presenting: kill) { s in
                Button("Delete “\(s.name)”", role: .destructive) { Task { await lib.delete(s) } }
            } message: { _ in Text("It disappears from Spotify too. The original stays in the Files app, under Grail.") }
        }
    }

    @ViewBuilder private var adding: some View {
        if !lib.jobs.isEmpty { Section("Adding") { ForEach(lib.jobs) { j in JobRow(job: j) } }.listRowBackground(Color.clear) }
    }
    @ViewBuilder private func buttons(_ list: [Song]) -> some View {
        if !list.isEmpty, query.isEmpty {
            HStack(spacing: 12) {
                Button { player.play(list[0], in: list) } label: { Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity) }
                Button { let s = list.shuffled(); player.play(s[0], in: s) } label: { Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity) }
            }
            .font(.headline).buttonStyle(.glass).controlSize(.large).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
    }
    private func songs(_ list: [Song]) -> some View {
        Section { ForEach(list) { s in row(s, list) } } footer: {
            if !list.isEmpty { Text(list.count == 1 ? "1 song" : "\(list.count) songs").frame(maxWidth: .infinity).listRowSeparator(.hidden) }
        }
    }
    private func row(_ s: Song, _ list: [Song]) -> some View {
        SongRow(song: s, cover: lib.cover(s), on: player.item?.id == s.id, playing: player.playing, sound: Sounds.shared.of(s), play: { player.play(s, in: list) }, edit: { edit = s }, kill: { kill = s })
            .swipeActions(edge: .leading) { Button("Queue", systemImage: "text.badge.plus") { player.enqueue(s) }.tint(.grape) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash") { kill = s }.tint(.red)
                Button("Edit", systemImage: "pencil") { edit = s }.tint(.indigo)
            }
            .listRowBackground(Color.clear)
    }
    @ViewBuilder private func empty(_ list: [Song]) -> some View {
        if lib.songs.isEmpty, lib.jobs.isEmpty {
            if lib.reading { ProgressView("Reading your songs") } else {
                ContentUnavailableView { Label("No Songs", systemImage: "music.note") } description: { Text("Songs you add show up here and in Spotify's local files.") } actions: { Button("Find on YouTube", systemImage: "magnifyingglass") { tab = 1 }.buttonStyle(.glassProminent) }
            }
        } else if list.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
    }
    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            Picker("Sort By", selection: $sort) { Label("Title", systemImage: "textformat").tag("title"); Label("Artist", systemImage: "music.mic").tag("artist"); Label("Recently Added", systemImage: "clock").tag("added") }
            Divider()
            Toggle("Keep Playing Over Other Apps", systemImage: "square.stack.3d.up.fill", isOn: $player.over)
            Button("Clean Up Names", systemImage: "sparkles") { clean = true }.disabled(lib.songs.isEmpty)
            Button("Change Folder", systemImage: "folder") { pick = true }
        }
    }
}

struct SongRow: View {
    let song: Song; let cover: URL?; let on: Bool; let playing: Bool
    var sound: Sound? = nil
    let play: () -> Void, edit: () -> Void, kill: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    Cover(url: cover, size: 50, radius: 7).overlay {
                        if on { ZStack { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.black.opacity(0.5)); Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: playing).foregroundStyle(.white) } }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.label).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Text(song.artist.isEmpty ? "Unknown artist" : song.artist).font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("\(song.label), \(song.artist)").accessibilityAddTraits(on ? .isSelected : [])
            if let sound { Image(systemName: "slider.horizontal.3").font(.footnote).foregroundStyle(.tint).accessibilityLabel("Saved sound: \(sound.text)") }
            Menu {
                if let sound { Section("Saved sound: " + (sound.text.isEmpty ? "Normal" : sound.text)) { Button("Remove Saved Sound", systemImage: "slider.horizontal.3") { Sounds.shared.remove(song) } } }
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { Player.shared.enqueue(song, first: true) }
                Button("Add to Queue", systemImage: "text.badge.plus") { Player.shared.enqueue(song) }
                Divider()
                Button("Edit", systemImage: "pencil", action: edit)
                Button("Delete", systemImage: "trash", role: .destructive, action: kill)
            } label: { Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(.rect) }
            .accessibilityLabel("More")
        }
    }
}

struct JobRow: View {
    let job: Job
    var body: some View {
        HStack(spacing: 12) {
            Cover(url: job.video.thumb, size: 50, radius: 7)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.video.title.isEmpty ? "YouTube link" : job.video.title).lineLimit(1)
                if let e = job.error { Text(e).font(.footnote).foregroundStyle(.red) }
                else if job.step == "Downloading" { ProgressView(value: job.progress).accessibilityLabel("Downloading") }
                else { Text(job.step).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if job.error != nil { Button("Retry", systemImage: "arrow.clockwise") { Library.shared.retry(job) }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            Button("Cancel", systemImage: "xmark") { Library.shared.cancel(job) }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }
}

/// Shows every new name before anything is changed. Names typed by hand are never in the list.
struct CleanView: View {
    struct Idea: Identifiable { 
        let song: Song
        let title: String
        let artist: String
        var on = true
        var id: String { song.id }
    }
    @Environment(\.dismiss) private var dismiss
    @State private var ideas: [Idea] = []
    @State private var looked = 0
    @State private var total = 0
    @State private var busy = true
    @State private var saving = false
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            List {
                if busy { Section { ProgressView(value: Double(looked), total: Double(max(total, 1))) { Text("Checking \(min(looked + 1, max(total, 1))) of \(total)") } } }
                Section {
                    ForEach($ideas) { $i in
                        Toggle(isOn: $i.on) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(i.title); Text(i.artist).font(.subheadline).foregroundStyle(.secondary)
                                Text("Was \(i.song.name), \(i.song.artist)").font(.footnote).foregroundStyle(.tertiary)
                            }
                        }
                    }
                } footer: { if !ideas.isEmpty { Text("Names you typed yourself are left alone.") } }
            }
            .overlay { if let problem, ideas.isEmpty { ContentUnavailableView { Label("Can't Check Names", systemImage: "wifi.exclamationmark") } description: { Text(problem) } actions: { SettingsButton() } } else if !busy, ideas.isEmpty { ContentUnavailableView("Names Look Good", systemImage: "checkmark.circle", description: Text("There is nothing to clean up.")) } }
            .scrollContentBackground(.hidden).background(Color.night.ignoresSafeArea())
            .navigationTitle("Clean Up Names").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { if saving { ProgressView() } else { Button("Save", role: .confirm) { save() }.disabled(busy || !ideas.contains(where: \.on)) } }
            }
            .interactiveDismissDisabled(saving)
            .task { await look() }
        }
    }
    private func look() async {
        let l = Library.shared.songs.filter { !$0.hand && !$0.atBottom }
        total = l.count
        for s in l {
            if Task.isCancelled { return }
            let g = s.artist.isEmpty ? Names.split(s.name) : (title: s.name, artist: s.artist)
            let r = await Names.real(g.title, g.artist, raw: s.name) { try await Tube.search($0).prefix(12).map { ($0.title, $0.channel) } }
            if !r.sure, let d = Net.down { problem = d; busy = false; return }
            if !r.title.isEmpty, r.title != s.title || r.artist != s.artist { withAnimation { ideas.append(Idea(song: s, title: r.title, artist: r.artist)) } }
            looked += 1
        }
        busy = false
    }
    private func save() {
        saving = true
        Task {
            var bad = 0
            for i in ideas where i.on { do { try await Library.shared.save(i.song, .init(title: i.title, artist: i.artist, hand: false)) } catch { bad += 1 } }
            saving = false; dismiss()
            if bad > 0 { try? await Task.sleep(for: .seconds(0.6)); Library.shared.alert = "\(bad) \(bad == 1 ? "song" : "songs") couldn't be saved." }
        }
    }
}
