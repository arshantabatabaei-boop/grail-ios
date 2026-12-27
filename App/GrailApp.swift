import SwiftUI

extension Color {
    static let night = Color(red: 0.027, green: 0.016, blue: 0.047)
    static let grape = Color(red: 0.70, green: 0.52, blue: 1.0)
}
func clock(_ t: Double) -> String { let s = max(0, Int(t.isFinite ? t : 0)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }

@main struct GrailApp: App {
    var body: some Scene { WindowGroup { Root().preferredColorScheme(.dark).tint(.grape) } }
}

struct Root: View {
    @State private var lib = Library.shared
    @State private var player = Player.shared
    @State private var tab = 0
    @State private var open = false
    @Namespace private var space
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if lib.folder == nil { Welcome() } else {
                TabView(selection: $tab) {
                    Tab("Songs", systemImage: "music.note.list", value: 0) { SongsView(tab: $tab) }
                    Tab("YouTube", systemImage: "magnifyingglass", value: 1, role: .search) { FindView() }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory(isEnabled: player.item != nil) { MiniPlayer(open: $open).matchedTransitionSource(id: "now", in: space) }
                .fullScreenCover(isPresented: $open) { NowPlaying().navigationTransition(.zoom(sourceID: "now", in: space)) }
                .onChange(of: player.item == nil) { _, none in if none { open = false } }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { lib.alert != nil }, set: { if !$0 { lib.alert = nil } })) { Button("OK") {} } message: { Text(lib.alert ?? "") }
        .onOpenURL { u in
            guard u.scheme == "grail", let s = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value else { return }
            open = false
            switch Tube.link(s) {
            case .video(let id): tab = 0; lib.add([Video(id: id, title: "", channel: "", length: "")])
            case .list: ForYou.shared.asked = s; tab = 1
            case nil: lib.alert = "That isn't a YouTube link."
            }
        }
        .onChange(of: lib.songs.map(\.title)) { GrailShortcuts.updateAppShortcutParameters() }
        .onChange(of: phase, initial: true) { _, p in if p == .active { Net.begin() } }
        .task(id: phase) { while phase == .active, !Task.isCancelled { await lib.scan(); try? await Task.sleep(for: .seconds(8)) } }  // the Mac may save songs meanwhile
        #if DEBUG
        .task { await Check.run(tab: $tab, open: $open) }
        .sheet(item: Binding(get: { Check.show.song }, set: { Check.show.song = $0 })) { CheckSheet(song: $0) }
        #endif
    }
}

struct Welcome: View {
    @State private var pick = false
    @State private var odd: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Spacer()
            Image(systemName: "record.circle.fill").font(.system(size: 72)).foregroundStyle(.tint).accessibilityHidden(true)
            Text("Connect Spotify").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 20) {
                Label("In Spotify, open Settings and turn on local audio files.", systemImage: "1.circle.fill")
                Label("Tap Choose Folder, then On My iPhone.", systemImage: "2.circle.fill")
                Label("Open the Spotify folder and tap Open.", systemImage: "3.circle.fill")
            }.foregroundStyle(.secondary)
            Spacer()
            Button { pick = true } label: { Text("Choose Folder").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.glassProminent)
        }
        .padding(28).background { Backdrop(url: nil) }
        .folderPicker($pick)
    }
}
struct FolderPicker: ViewModifier {
    @Binding var show: Bool
    @State private var odd: URL?
    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $show, allowedContentTypes: [.folder]) { r in
            guard case .success(let u) = r else { return }
            _ = u.startAccessingSecurityScopedResource()
            if u.lastPathComponent == "Spotify" || Library.looksRight(u) { Library.shared.connect(u) } else { odd = u }
        }
        .alert("Is this Spotify's folder?", isPresented: Binding(get: { odd != nil }, set: { if !$0 { odd = nil } }), presenting: odd) { u in
            Button("Use This Folder") { Library.shared.connect(u) }
            Button("Cancel", role: .cancel) { u.stopAccessingSecurityScopedResource() }
        } message: { Text("“\($0.lastPathComponent)” has no songs in it. Spotify only plays songs from its own folder.") }
    }
}
extension View { func folderPicker(_ b: Binding<Bool>) -> some View { modifier(FolderPicker(show: b)) } }

/// The playing cover cut into the grooves of a giant record. A still picture, so it costs nothing while scrolling.
struct Backdrop: View {
    let url: URL?
    var dim = 0.0
    @State private var im: CGImage?
    private static let made = NSCache<NSString, CGImage>()
    var body: some View {
        Color.night
            .overlay { if let im { Image(decorative: im, scale: 1).resizable().scaledToFill().opacity(1 - dim).id(url).transition(.opacity) } }
            .clipped().ignoresSafeArea()
            .task(id: url) {
                let k = (url?.absoluteString ?? "none") as NSString
                if let h = Backdrop.made.object(forKey: k) { im = h; return }
                var c: CGImage?
                if let url { c = await PicCache.shared.get(url, 400) }
                let g = await Task.detached(priority: .utility) { [c] in Pic.grooves(c) }.value
                guard let g, !Task.isCancelled else { return }
                Backdrop.made.countLimit = 6
                Backdrop.made.setObject(g, forKey: k)
                withAnimation(.easeInOut(duration: 0.5)) { im = g }
            }
            .accessibilityHidden(true)
    }
}
