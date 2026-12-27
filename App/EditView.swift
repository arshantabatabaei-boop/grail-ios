import AVFoundation
import PhotosUI
import SwiftUI

struct Art: Equatable { var whole: Data; var square: Data }

struct EditView: View {
    let song: Song
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var bottom = false
    @State private var art: Art?
    @State private var shown: CGImage?
    @State private var keep: [ClosedRange<Double>]?
    @State private var original = false
    @State private var saving = false
    @State private var finding = false
    @State private var error: String?
    @State private var missing: String?
    @State private var ready = false
    @State private var page: String?
    private var full: String { (bottom ? Song.last : "") + title.trimmingCharacters(in: .whitespaces) }
    private var changed: Bool { full != song.title || artist != song.artist || art != nil || keep != nil || original }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Group {
                            if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFill().frame(width: 190, height: 190).clipShape(.rect(cornerRadius: 14, style: .continuous)) }
                            else { Cover(url: Library.shared.cover(song), size: 190, radius: 14, px: 700) }
                        }
                        HStack {
                            Button("Change Cover", systemImage: "photo.fill") { page = "cover" }
                            Button("Adjust", systemImage: "crop") { page = "adjust" }
                        }.buttonStyle(.glass)
                    }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
                Section {
                    TextField("Title", text: $title); TextField("Artist", text: $artist)
                    Button { find() } label: { HStack { Label("Find Real Name", systemImage: "sparkles").labelStyle(.tile(.purple)); Spacer(); if finding { ProgressView() } } }.disabled(finding || title.isEmpty)
                }.autocorrectionDisabled()
                Section { Toggle(isOn: $bottom) { Label("Keep at Bottom of List", systemImage: "arrow.down.to.line").labelStyle(.tile(.indigo)) } } footer: { Text("Moves the song below Z when Spotify sorts by title.") }
                Section {
                    NavigationLink { CutView(song: song, keep: $keep) } label: { LabeledContent { Text(keep.map { "Now \(clock($0.reduce(0) { $0 + $1.upperBound - $1.lowerBound }))" } ?? clock(song.duration)) } label: { Label("Cut Song", systemImage: "scissors").labelStyle(.tile(.pink)) } }.disabled(original)
                    if !song.kept.isEmpty { Toggle(isOn: $original) { Label("Bring Back Original Sound", systemImage: "arrow.uturn.backward").labelStyle(.tile(.blue)) }.disabled(keep != nil) }
                } footer: { Text("Grail keeps the original in the Files app.") }
            }
            .scrollContentBackground(.hidden).background(Color.night.ignoresSafeArea())
            .navigationDestination(item: $page) { p in
                if p == "cover" { CoverPicker(query: "\(artist) \(title)", title: title, artist: artist, now: Library.shared.cover(song), art: $art) } else { CropView(source: whole(), art: $art) }
            }
            .navigationTitle("Edit Song").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { if saving { ProgressView() } else { Button("Save", role: .confirm) { save() }.disabled(!changed || title.trimmingCharacters(in: .whitespaces).isEmpty) } }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
            .alert("Couldn't Look It Up", isPresented: Binding(get: { missing != nil }, set: { if !$0 { missing = nil } })) { SettingsButton(); Button("OK", role: .cancel) {} } message: { Text(missing ?? "") }
        }
        .interactiveDismissDisabled(saving || changed)
        .onAppear { if !ready { title = song.name; artist = song.artist; bottom = song.atBottom; ready = true } }
        .onChange(of: art) { _, a in shown = a.flatMap { Pic.load($0.square, max: 700) } }
    }
    private func whole() -> Data? { art?.whole ?? (try? Data(contentsOf: Library.wholeFile(song.id))) ?? Library.shared.cover(song).flatMap { try? Data(contentsOf: $0) } }
    private func find() {
        finding = true
        Task {
            let g = artist.isEmpty ? Names.split(title) : (title: title, artist: artist)
            let r = await Names.real(g.title, g.artist, raw: title) { try await Tube.search($0).prefix(12).map { ($0.title, $0.channel) } }
            if !r.sure, let d = Net.down { missing = d } else if !r.title.isEmpty { title = r.title; artist = r.artist }
            finding = false
        }
    }
    private func save() {
        saving = true
        Task {
            do {
                try await Library.shared.save(song, .init(title: full, artist: artist.trimmingCharacters(in: .whitespaces), cover: art?.square, whole: art?.whole, keep: keep, original: original, hand: full != song.title || artist != song.artist))
                dismiss()
            } catch { self.error = error.localizedDescription; saving = false }
        }
    }
}

/// A wall of whole pictures. Tap one to try it on the song at the top, then keep it.
struct CoverPicker: View {
    @State var query: String
    var title = ""
    var artist = ""
    var now: URL?
    @Binding var art: Art?
    @Environment(\.dismiss) private var dismiss
    @State private var found: [Found] = []
    @State private var busy = true
    @State private var adding = false
    @State private var dry = false
    @State private var page = 0
    @State private var next: [Pin.Lane] = []
    @State private var trying: Found?
    @State private var tried: Art?
    @State private var shown: CGImage?
    @State private var load: Task<Void, Never>?
    @State private var photo: PhotosPickerItem?
    @State private var bad = false
    @State private var pin = Pin.shared
    @State private var login = false
    @State private var first: String?
    @State private var back: [(q: String, found: [Found], next: [Pin.Lane], page: Int, dry: Bool)] = []
    @State private var keep = false  // going back: the pictures are already here
    private struct Ask: Equatable { let on: Bool; let q: String }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(rows(g.size.width - 24)) { r in
                        HStack(spacing: 6) { ForEach(r.items) { tile($0, r.height) }; if r.last { Spacer(minLength: 0) } }.frame(height: r.height)
                    }
                    if !found.isEmpty, !busy, !dry {
                        Button { Task { await more() } } label: { if adding { ProgressView().frame(width: 90) } else { Label("Load More", systemImage: "arrow.down.circle.fill") } }.buttonStyle(.glass).controlSize(.large).disabled(adding).padding(.vertical, 18)
                    }
                }.padding(12)
            }
            .overlay { if busy, found.isEmpty { ProgressView() } else if found.isEmpty { if let d = Net.down { ContentUnavailableView { Label("Can't Search", systemImage: "wifi.exclamationmark") } description: { Text(d) } actions: { SettingsButton() } } else { ContentUnavailableView.search(text: query) } } }
        }
        .safeAreaInset(edge: .top, spacing: 0) { sleeve }
        .background(Color.night.ignoresSafeArea())
        .navigationTitle("Cover").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Song, person or mood")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis") {
                    PhotosPicker(selection: $photo, matching: .images) { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
                    if pin.on { Button("Disconnect Pinterest", systemImage: "pin.slash", role: .destructive) { Task { await pin.leave() } } }
                    else { Button("Connect Pinterest", systemImage: "pin") { login = true } }
                }
            }
            ToolbarItem(placement: .confirmationAction) { Button("Use", role: .confirm) { art = tried; dismiss() }.disabled(tried == nil) }
        }
        .sheet(isPresented: $login) { PinLogin() }
        .task(id: Ask(on: pin.on, q: query)) { await search() }
        .onChange(of: photo) { _, p in
            guard let p else { return }
            trying = nil; tried = nil
            load?.cancel()
            load = Task { if let d = try? await p.loadTransferable(type: Data.self), let c = await Task.detached(operation: { Pic.cover(d) }).value { wear(c) } else { bad = true } }
        }
        .alert("That picture didn't open", isPresented: $bad) { Button("OK") {} }
        #if DEBUG
        .task { if UserDefaults.standard.string(forKey: "check") == "cover" { while found.count < 6 { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return } }; take(found[1]) } }
        #endif
    }

    /// The song as it will look, always in view.
    private var sleeve: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                Record().frame(width: 96, height: 96).offset(x: 34)
                Group {
                    if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFill().frame(width: 104, height: 104).clipShape(.rect(cornerRadius: 10, style: .continuous)) }
                    else if let trying { Cover(url: trying.thumb, size: 104, radius: 10, px: 400) }
                    else { Cover(url: now, size: 104, radius: 10, px: 400) }
                }.shadow(color: .black.opacity(0.5), radius: 8, y: 4)
            }.frame(width: 132, height: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if let trying { Button("More Like This", systemImage: "sparkle.magnifyingglass") { similar(trying) }.buttonStyle(.glass).controlSize(.small) }
                else if !back.isEmpty { Button("Back", systemImage: "chevron.backward") { goBack() }.buttonStyle(.glass).controlSize(.small) }
                else if !pin.on { Button("Connect Pinterest", systemImage: "pin") { login = true }.buttonStyle(.glass).controlSize(.small) }
                else { Text("Tap a picture to try it on.").font(.footnote).foregroundStyle(.secondary) }
            }.frame(height: 100)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(Color.night)
        .animation(.snappy(duration: 0.2), value: trying)
    }
    private func tile(_ f: Found, _ h: Double) -> some View {
        Button { take(f) } label: {
            Picture(url: f.thumb, px: 480).frame(width: h * wide(f), height: h).clipShape(.rect(cornerRadius: 8, style: .continuous))
                .overlay { if trying == f { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.tint, lineWidth: 3); if tried == nil { ProgressView().tint(.white).padding(10).background(.black.opacity(0.6), in: .circle) } } }
                .overlay(alignment: .topLeading) { if f.group == "Saved" { Text("Saved").font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.65), in: .capsule).padding(6) } }
        }
        .buttonStyle(.plain).accessibilityLabel(f.label)
        .contextMenu { Button("More Like This", systemImage: "sparkle.magnifyingglass") { similar(f) } }
    }

    // MARK: rows that fill the width without cropping or stretching anything

    private struct Row: Identifiable { let id: String; let items: [Found]; let height: Double; let last: Bool }
    private func wide(_ f: Found) -> Double { min(2.1, max(0.55, f.r)) }
    private func rows(_ w: Double) -> [Row] {
        guard w > 0 else { return [] }
        var out: [Row] = [], line: [Found] = [], sum = 0.0
        for f in found {
            line.append(f); sum += wide(f)
            let h = (w - Double(line.count - 1) * 6) / sum
            if h <= 150 { out.append(Row(id: line[0].id, items: line, height: h, last: false)); line = []; sum = 0 }
        }
        if !line.isEmpty { out.append(Row(id: line[0].id, items: line, height: min(130, (w - Double(line.count - 1) * 6) / sum), last: true)) }
        return out
    }

    // MARK: finding

    private func search() async {
        if keep { keep = false; return }
        busy = true
        if first == nil { first = query; await pin.check() }
        try? await Task.sleep(for: .milliseconds(350)); if Task.isCancelled { return }
        // Pinterest knows people and moods, not the names of leaks.
        async let pins = pin.find(query == first && !artist.isEmpty ? [query, "\(artist) aesthetic"] : [query])
        let r = await CoverSearch.find(query); if Task.isCancelled { return }
        found = r; page = 0; dry = false
        let p = await pins; if Task.isCancelled { return }
        next = p.next
        found = Tube.unique(Array(r.prefix(1)) + mix(p.found, Array(r.dropFirst())))
        busy = false
    }
    private func mix(_ a: [Found], _ b: [Found]) -> [Found] {
        var out: [Found] = []
        for i in 0..<max(a.count, b.count) { if i < a.count { out.append(a[i]) }; if i < b.count { out.append(b[i]) } }
        return out
    }
    /// The next pictures always go last, so the ones being looked at stay where they are.
    private func more() async {
        let q = query, words = query == first ? [artist, "\(artist) album", title, "\(artist) live"] : ["\(query) cover", "\(query) album", "\(query) art"]
        adding = true
        defer { adding = false }
        let w = page < words.count ? words[page] : ""
        page += 1
        async let covers = w.trimmingCharacters(in: .whitespaces).isEmpty ? [] : CoverSearch.find(w)
        let p = next.isEmpty ? (found: [], next: []) : await pin.find([], next: next), c = await covers
        guard q == query else { return }
        next = p.next
        let was = found.count
        found = Tube.unique(found + mix(p.found, c))
        dry = next.isEmpty && page >= words.count
        if found.count == was, Net.down != nil { Library.shared.alert = Net.down }
    }
    private func similar(_ f: Found) {
        let w = (f.like.isEmpty ? f.label : f.like).replacingOccurrences(of: "This may contain:", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
        back.append((query, found, next, page, dry))
        found = []; trying = nil
        query = w
    }
    private func goBack() {
        guard let b = back.popLast() else { return }
        keep = b.q != query
        found = b.found; next = b.next; page = b.page; dry = b.dry; query = b.q; busy = false
    }

    // MARK: trying one on

    private func take(_ f: Found) {
        load?.cancel()
        if trying == f, tried != nil { art = tried; dismiss(); return }
        trying = f; tried = nil; shown = nil
        load = Task {
            do { let c = try await Task.detached { try await CoverSearch.get(f) }.value; if !Task.isCancelled { wear(c) } }
            catch { if !Task.isCancelled { trying = nil; bad = true } }
        }
    }
    private func wear(_ c: (whole: Data, square: Data)) { tried = Art(whole: c.whole, square: c.square); shown = Pic.load(c.square, max: 400) }
}

struct CropView: View {
    let source: Data?
    @Binding var art: Art?
    @Environment(\.dismiss) private var dismiss
    @State private var im: CGImage?
    @State private var cut = Cut(x: 0, y: 0, side: 1)
    @State private var from: Cut?
    @State private var spots: [(name: String, cut: Cut)] = []
    private var ratio: Double { im.map { Double($0.width) / Double($0.height) } ?? 1 }
    private var most: Double { min(1, 1 / ratio) }
    var body: some View {
        VStack(spacing: 24) {
            if let im {
                Color.clear.aspectRatio(ratio, contentMode: .fit).overlay {
                    GeometryReader { g in
                        let w = g.size.width, s = cut.side * w, x = cut.x * w, y = cut.y * g.size.height
                        ZStack(alignment: .topLeading) {
                            Image(decorative: im, scale: 1).resizable()
                            Rectangle().fill(.black.opacity(0.6)).mask { ZStack(alignment: .topLeading) { Rectangle(); Rectangle().frame(width: s, height: s).offset(x: x, y: y).blendMode(.destinationOut) }.compositingGroup() }
                            Rectangle().strokeBorder(.white, lineWidth: 2).frame(width: s, height: s).offset(x: x, y: y)
                        }
                        .contentShape(.rect)
                        .gesture(DragGesture().onChanged { v in let b = from ?? cut; from = b; put(b.x + v.translation.width / w, b.y + v.translation.height / g.size.height, b.side) }.onEnded { _ in from = nil })
                        .simultaneousGesture(MagnifyGesture().onChanged { v in let b = from ?? cut; from = b; size(b, b.side * v.magnification) }.onEnded { _ in from = nil })
                    }
                }.clipShape(.rect(cornerRadius: 12, style: .continuous)).frame(maxHeight: 440).accessibilityLabel("Picture. Drag to move the square.")
                HStack { Image(systemName: "minus.magnifyingglass"); Slider(value: Binding(get: { cut.side }, set: { size(cut, $0) }), in: (most * 0.3)...most).accessibilityLabel("Square size"); Image(systemName: "square") }.foregroundStyle(.secondary)
                HStack { ForEach(spots, id: \.name) { p in Button(p.name) { withAnimation(.snappy) { cut = p.cut } } } }.buttonStyle(.glass)
            } else if source == nil { ContentUnavailableView("No Cover Yet", systemImage: "photo") } else { ProgressView() }
            Spacer()
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.night.ignoresSafeArea())
        .navigationTitle("Adjust Cover").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", role: .confirm) { if let source, let im { art = Art(whole: source, square: Pic.crop(im, cut)) }; dismiss() }.disabled(im == nil) }
        .task {
            guard let source, im == nil else { return }
            let r = await Task.detached { () -> (CGImage, [(name: String, cut: Cut)])? in
                guard let i = Pic.load(source) else { return nil }
                return (i, Square.spots(Square.look(Pic.load(source, max: 1000) ?? i), Double(i.width), Double(i.height)))
            }.value
            if let r { spots = r.1; cut = r.1[0].cut; im = r.0 }
        }
    }
    private func put(_ x: Double, _ y: Double, _ s: Double) { cut = Cut(x: min(max(0, x), 1 - s), y: min(max(0, y), max(0, 1 - s * ratio)), side: s) }
    private func size(_ b: Cut, _ n: Double) { let s = min(max(n, most * 0.3), most); put(b.x + (b.side - s) / 2, b.y + (b.side - s) * ratio / 2, s) }
}

struct CutView: View {
    let song: Song
    @Binding var keep: [ClosedRange<Double>]?
    @Environment(\.dismiss) private var dismiss
    @State private var peaks: [Float] = []
    @State private var a = 0.0
    @State private var b = 0.0
    @State private var remove = true
    @State private var b0 = 0.0
    private var touched: Bool { a != 0 || b != b0 || !remove }
    @State private var av = AVPlayer.silentInTests()
    @State private var at = 0.0
    @State private var on = false      // hearing the result, with the cut left out
    @State private var plain = false   // hearing the song as it is
    @State private var held = false
    @State private var watch: Any?
    private var parts: [ClosedRange<Double>] { remove ? [(0.0, a), (b, song.duration)].filter { $0.1 - $0.0 > 0.05 }.map { $0.0...$0.1 } : [a...b] }
    private var left: Double { parts.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
    var body: some View {
        VStack(spacing: 20) {
            Picker("Mode", selection: $remove) { Text("Remove Selection").tag(true); Text("Keep Selection").tag(false) }.pickerStyle(.segmented)
            GeometryReader { g in
                let w = g.size.width, d = max(song.duration, 0.1)
                ZStack(alignment: .leading) {
                    Canvas { c, s in
                        guard !peaks.isEmpty else { return }
                        let n = CGFloat(peaks.count), step = s.width / n
                        for (i, p) in peaks.enumerated() {
                            let t = (Double(i) + 0.5) / Double(n) * d, inside = t >= a && t <= b, h = max(2, CGFloat(p) * s.height * 0.92)
                            c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step, y: (s.height - h) / 2, width: max(1, step * 0.6), height: h), cornerRadius: 1), with: .color(inside == remove ? .white.opacity(0.2) : .grape))
                        }
                    }
                    if peaks.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                    handle($a, 0...max(0, b - 0.5), w, d, "Start"); handle($b, min(d, a + 0.5)...d, w, d, "End")
                    Rectangle().fill(.white).frame(width: 2).offset(x: at / d * w - 1).allowsHitTesting(false)
                }.contentShape(.rect).gesture(drag(w, d))
                // The line's own grip sits under the wave, so it never fights with the purple handles.
                ZStack(alignment: .topLeading) {
                    Color.clear
                    Rectangle().fill(.white).frame(width: 2, height: 12).offset(x: at / d * w - 1)
                    Circle().fill(.white).frame(width: held ? 26 : 20, height: held ? 26 : 20).shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                        .frame(width: 44, height: 44).offset(x: at / d * w - 22)
                }
                .frame(width: w, height: 44).contentShape(.rect).gesture(drag(w, d)).offset(y: 150)
                .animation(.snappy(duration: 0.15), value: held)
                .accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(at))
                .accessibilityAdjustableAction { go(min(max(at + ($0 == .increment ? 5 : -5), 0), d)) }
            }.coordinateSpace(.named("wave")).frame(height: 194)
            HStack(spacing: 12) {
                Button("Start Here", systemImage: "arrow.right.to.line") { a = min(at, song.duration - 0.5); if b < a + 0.5 { b = song.duration } }.disabled(at > song.duration - 0.5)
                Spacer(minLength: 0)
                Button { play() } label: { Image(systemName: plain ? "pause.fill" : "play.fill").font(.title2).frame(width: 40, height: 40).contentTransition(.symbolEffect(.replace)) }
                    .buttonBorderShape(.circle).accessibilityLabel(plain ? "Pause" : "Play")
                Spacer(minLength: 0)
                Button("End Here", systemImage: "arrow.left.to.line") { b = max(at, 0.5); if a > b - 0.5 { a = 0 } }.disabled(at < 0.5)
            }.buttonStyle(.glass)
            Text("\(clock(at)) / \(clock(song.duration))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary).padding(.top, -14)
            HStack { step("Start", $a, 0...max(0, b - 0.5)); Spacer(); step("End", $b, min(song.duration, a + 0.5)...max(song.duration, 0.1)) }
            Button { listen() } label: { Label(on ? "Stop" : "Listen to Result", systemImage: on ? "stop.fill" : "play.fill").frame(maxWidth: .infinity) }.buttonStyle(.glass).controlSize(.large)
            Text(!touched ? "Drag the purple handles, or move the white line and tap Start Here or End Here." : left < 3 ? "Leave at least 3 seconds." : "The song will be \(clock(left)) long.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(20).background(Color.night.ignoresSafeArea())
        .navigationTitle("Cut Song").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", role: .confirm) { keep = left > song.duration - 0.1 ? nil : parts; dismiss() }.disabled(left < 3 || !touched) }
        .task {
            guard peaks.isEmpty, let u = Library.shared.url(song) else { return }
            if b == 0 { b = min(song.duration, max(1, song.duration * 0.1)); b0 = b }
            Player.shared.pause()
            av.replaceCurrentItem(with: AVPlayerItem(url: u))
            watch = av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { t in MainActor.assumeIsolated { tick(t.seconds) } }
            peaks = await Task.detached { await CutView.wave(u, 110) }.value
        }
        .onDisappear { av.pause(); if let watch { av.removeTimeObserver(watch) }; watch = nil }
    }
    private func handle(_ v: Binding<Double>, _ r: ClosedRange<Double>, _ w: CGFloat, _ d: Double, _ name: String) -> some View {
        Capsule().fill(.tint).frame(width: 6).frame(width: 44).contentShape(.rect).offset(x: v.wrappedValue / d * w - 22)
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave")).onChanged { v.wrappedValue = min(max($0.location.x / w * d, r.lowerBound), r.upperBound) })
            .accessibilityElement().accessibilityLabel(name).accessibilityValue(clock(v.wrappedValue))
            .accessibilityAdjustableAction { v.wrappedValue = min(max(v.wrappedValue + ($0 == .increment ? 1 : -1), r.lowerBound), r.upperBound) }
    }
    private func step(_ n: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        VStack(spacing: 6) {
            Text("\(n) \(clock(v.wrappedValue)).\(Int(v.wrappedValue * 10) % 10)").font(.subheadline.monospacedDigit())
            Stepper(n) { v.wrappedValue = min(v.wrappedValue + 0.1, r.upperBound) } onDecrement: { v.wrappedValue = max(v.wrappedValue - 0.1, r.lowerBound) }.labelsHidden()
        }
    }
    private func drag(_ w: CGFloat, _ d: Double) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("wave"))
            .onChanged { v in held = true; on = false; at = min(max(v.location.x / w * d, 0), d) }
            .onEnded { _ in go(min(at, max(0, d - 0.1))); if !plain { av.pause() }; held = false }
    }
    private func play() {
        if plain { av.pause(); plain = false; return }
        on = false; plain = true
        if at >= song.duration - 0.2 { go(0) }
        av.play()
    }
    private func go(_ t: Double) { at = t; av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    /// Plays a few seconds up to the cut, jumps over it, and carries on.
    private func listen() {
        if on { av.pause(); on = false; return }
        plain = false
        guard let f = parts.first else { return }
        go(remove && a > 0.05 ? max(0, a - 3) : f.lowerBound); av.play(); on = true
    }
    private func tick(_ t: Double) {
        guard !held else { return }
        at = t
        if plain, t >= song.duration - 0.05 { plain = false; av.pause() }
        guard on else { return }
        if remove, t >= a, t < b - 0.02 { if b >= song.duration - 0.1 { av.pause(); on = false } else { go(b) } }
        else if t >= (remove ? song.duration - 0.05 : b) { av.pause(); on = false }
    }
    nonisolated static func wave(_ u: URL, _ n: Int) async -> [Float] {
        let asset = AVURLAsset(url: u)
        guard let t = try? await asset.loadTracks(withMediaType: .audio).first, let d = try? await asset.load(.duration).seconds, let r = try? AVAssetReader(asset: asset) else { return [] }
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1])
        o.alwaysCopiesSampleData = false
        r.add(o)
        guard r.startReading() else { return [] }
        var out = [Float](repeating: 0, count: n), i = 0
        let per = max(1, Int(d * 8000) / n)
        while let s = o.copyNextSampleBuffer(), let k = CMSampleBufferGetDataBuffer(s) {
            var v = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(k) / 2)
            let bytes = v.count * 2
            v.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(k, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            for x in v { out[min(n - 1, i / per)] += Float(abs(Int(x))); i += 1 }
        }
        let top = max(out.max() ?? 1, 1)
        return out.map { pow($0 / top, 0.8) }
    }
}
