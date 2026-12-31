import SwiftUI

/// What plays next: the songs you picked first, then the rest of the list.
struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var lib = Library.shared
    var body: some View {
        let rest = player.coming()
        NavigationStack {
            List {
                if !player.queue.isEmpty {
                    Section {
                        ForEach(player.queue) { n in
                            if let s = lib.songs.first(where: { $0.id == n.song }) { line(s) { player.jump(n) } }
                        }
                        .onDelete { player.dequeue($0) }.onMove { player.reorder($0, $1) }
                    } header: { HStack { Text("Queue"); Spacer(); Button("Clear") { withAnimation { player.clearQueue() } }.font(.subheadline) } }
                    .listRowBackground(Color.clear)
                }
                if !rest.isEmpty {
                    Section("Then") { ForEach(rest) { s in line(s) { player.playFromList(s) } } }.listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.night.ignoresSafeArea())
            .overlay { if player.queue.isEmpty, rest.isEmpty { ContentUnavailableView("Nothing in Line", systemImage: "list.bullet", description: Text("Swipe a song to the right to add it.")) } }
            .navigationTitle("Playing Next").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
    private func line(_ s: Song, _ play: @escaping () -> Void) -> some View {
        Button(action: play) {
            HStack(spacing: 12) {
                Cover(url: lib.cover(s), size: 44, radius: 7)
                VStack(alignment: .leading, spacing: 2) { Text(s.label); Text(s.artist.isEmpty ? "Unknown artist" : s.artist).font(.subheadline).foregroundStyle(.secondary) }.lineLimit(1)
                Spacer(minLength: 0)
            }.contentShape(.rect)
        }.buttonStyle(.plain)
    }
}
