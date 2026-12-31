import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Binding var open: Bool
    @State private var player = Player.shared
    @State private var from: Double?
    @State private var wide: CGFloat = 1
    private var part: Double { player.duration > 0 ? min(1, max(0, player.time / player.duration)) : 0 }
    var body: some View {
        HStack(spacing: 12) {
            Button { open = true } label: {
                HStack(spacing: 10) {
                    Cover(url: player.item?.cover, size: 32, radius: 6)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.item?.title ?? "").font(.subheadline.weight(.medium))
                        Text(from == nil ? player.note ?? player.item?.artist ?? "" : "\(clock(player.time)) of \(clock(player.duration))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Opens the player")
            PlayButton(size: 20).frame(width: 36, height: 40)
            if player.item?.preview == true { Button("Stop", systemImage: "xmark") { player.stop() }.labelStyle(.iconOnly) }
            else { Button("Next", systemImage: "forward.fill") { player.skip(1) }.labelStyle(.iconOnly) }
        }
        .animation(.snappy, value: player.note)
        .buttonStyle(.plain).padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Capsule().fill(.white.opacity(0.18)).frame(height: from == nil ? 3 : 6)
                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.tint).frame(width: g.size.width * part) } }
                .animation(.snappy(duration: 0.2), value: from == nil)
                .padding(.horizontal, 22).padding(.bottom, 3)
                .accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(player.time))
                .accessibilityAdjustableAction { player.seek(min(max(player.time + ($0 == .increment ? 10 : -10), 0), player.duration)) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = max(1, $0 - 44) }
        // Sliding anywhere on the bar moves the line, because the line itself is too thin to hit.
        .highPriorityGesture(DragGesture(minimumDistance: 8).onChanged { v in
            guard player.duration > 0, from != nil || abs(v.translation.width) > abs(v.translation.height) else { return }
            let start = from ?? player.time
            from = start; player.scrubbing = true
            player.time = min(max(start + v.translation.width / wide * player.duration, 0), player.duration)
        }.onEnded { _ in if from != nil { player.seek(player.time) }; from = nil; player.scrubbing = false })
        .sensoryFeedback(.selection, trigger: from == nil)
    }
}
struct PlayButton: View {
    let size: CGFloat
    @State private var player = Player.shared
    var body: some View {
        Button { player.toggle() } label: {
            ZStack {
                if player.loading { ProgressView() }
                else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: size)).contentTransition(.symbolEffect(.replace)) }
            }.frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(player.playing ? "Pause" : "Play").sensoryFeedback(.impact(weight: .light), trigger: player.playing)
    }
}

/// A record drawn once and moved as one layer.
struct Record: View {
    var body: some View {
        Canvas { c, s in
            let m = CGPoint(x: s.width / 2, y: s.height / 2), R = s.width / 2
            func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2)) }
            c.fill(ring(R), with: .color(Color(red: 0.06, green: 0.035, blue: 0.1)))
            for i in stride(from: R * 0.4, to: R - 3, by: 3) { c.stroke(ring(i), with: .color(Color.grape.opacity(Int(i) % 21 < 3 ? 0.05 : 0.17)), lineWidth: 0.8) }
            c.fill(ring(R - 1), with: .conicGradient(Gradient(colors: [.clear, .white.opacity(0.16), .clear, .clear, .white.opacity(0.12), .clear, .clear]), center: m, angle: .degrees(-120)))
            c.fill(ring(R * 0.34), with: .color(.grape)); c.fill(ring(R * 0.045), with: .color(.night))
        }.drawingGroup().accessibilityHidden(true)
    }
}

struct Route: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .white; v.activeTintColor = UIColor(Color.grape); return v }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

struct NowPlaying: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var player = Player.shared
    @State private var edit: Song?
    @State private var words = false
    @State private var car = false
    @State private var line = false
    var body: some View {
        let song = Library.shared.songs.first { $0.id == player.item?.id }
        GeometryReader { g in
            let side = min(g.size.width - 72, g.size.height * 0.42)
            VStack(spacing: 0) {
                if words { LyricsView().padding(.top, 56).transition(.opacity) } else {
                Spacer(minLength: side * 0.24)
                ZStack {
                    Record().frame(width: side * 0.94, height: side * 0.94).offset(y: player.playing ? -side * 0.27 : -side * 0.04)
                        .animation(still ? nil : .spring(response: 0.7, dampingFraction: 0.78), value: player.playing)
                    Cover(url: player.item?.cover, size: side, radius: 14, px: 1200).shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                }.transition(.opacity)
                }
                Spacer(minLength: 24)
                VStack(spacing: 22) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(player.item?.title ?? "").font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
                            Text(player.item?.artist ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        if let song { Button("Edit", systemImage: "pencil") { edit = song }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.white) }
                    }
                    Scrubber()
                    HStack {
                        Button { player.repeats.toggle() } label: {
                            Image(systemName: player.repeats ? "repeat.1" : "repeat").font(.system(size: 20, weight: .semibold)).foregroundStyle(player.repeats ? Color.grape : .white.opacity(0.75)).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 60).contentShape(.rect)
                        }.accessibilityLabel("Repeat this song").accessibilityValue(player.repeats ? "On" : "Off").sensoryFeedback(.selection, trigger: player.repeats).disabled(player.item?.preview == true)
                        Spacer()
                        Button { player.back() } label: { Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 64, height: 60) }.accessibilityLabel("Previous")
                        Spacer(); PlayButton(size: 46).frame(width: 72, height: 72); Spacer()
                        Button { player.skip(1) } label: { Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 64, height: 60) }.accessibilityLabel("Next")
                        Spacer()
                        Button { line = true } label: {
                            Image(systemName: "list.bullet").font(.system(size: 20, weight: .semibold)).foregroundStyle(player.queue.isEmpty ? .white.opacity(0.75) : Color.grape).frame(width: 44, height: 60).contentShape(.rect)
                                .overlay(alignment: .topTrailing) { if !player.queue.isEmpty { Text("\(player.queue.count)").font(.caption2.bold().monospacedDigit()).foregroundStyle(Color.night).padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17).background(Color.grape, in: .capsule).offset(x: 4, y: 8) } }
                        }.accessibilityLabel("Queue").accessibilityValue(player.queue.isEmpty ? "Empty" : "\(player.queue.count) songs")
                    }.buttonStyle(.plain).padding(.horizontal, -6)
                    HStack(spacing: 0) {
                        BoostButton(kind: .bass); Spacer(minLength: 0); BoostButton(kind: .volume); Spacer(minLength: 0); BoostButton(kind: .speed); Spacer(minLength: 0)
                        Button { withAnimation(.smooth(duration: 0.35)) { words.toggle() } } label: { ToolFace(name: "Lyrics", icon: "quote.bubble.fill", on: words) }.buttonStyle(.plain)
                        Spacer(minLength: 0); SleepButton(); Spacer(minLength: 0)
                        VStack(spacing: 7) { Route().frame(width: 50, height: 50).toolGlass(false); Text("AirPlay").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).fixedSize() }.frame(width: 56).accessibilityElement(children: .contain).accessibilityLabel("AirPlay")
                    }.padding(.horizontal, -10)
                }.padding(.horizontal, 30)
                Spacer(minLength: 8)
            }.frame(width: g.size.width)
        }
        .background { Backdrop() }
        .overlay(alignment: .topLeading) { Button("Close", systemImage: "chevron.down") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.white).padding(.leading, 18) }
        .overlay(alignment: .topTrailing) { if player.item?.preview != true { Button("Car Mode", systemImage: "car.fill") { car = true }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(.white).padding(.trailing, 18) } }
        .fullScreenCover(isPresented: $car) { CarView() }
        #if DEBUG
        .task { let m = UserDefaults.standard.string(forKey: "check"); if m == "lyrics" { words = true }; if m == "queue" { try? await Task.sleep(for: .seconds(1)); line = true }; if m == "car" { try? await Task.sleep(for: .seconds(1)); car = true } }
        #endif
        .sheet(item: $edit) { EditView(song: $0) }
        .sheet(isPresented: $line) { QueueView().presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
    }
}
enum Boost: String {
    case bass = "Bass", volume = "Volume", speed = "Speed", reverb = "Reverb"
    var icon: String { switch self { case .bass: "hifispeaker.2.fill"; case .volume: "speaker.wave.3.fill"; case .speed: "gauge.with.dots.needle.67percent"; case .reverb: "dot.radiowaves.left.and.right" } }
    /// Where the song is as it was made.
    var rest: Double { self == .speed ? 0.5 : 0 }
    @MainActor var value: Double {
        get { switch self { case .bass: Double(Bass.shared.amount); case .volume: Double(Bass.shared.loud); case .reverb: Double(Bass.shared.verb); case .speed: Double((Player.shared.speed - 0.7) / 0.6) } }
        nonmutating set { switch self { case .bass: Bass.shared.amount = Float(newValue); case .volume: Bass.shared.loud = Float(newValue); case .reverb: Bass.shared.verb = Float(newValue); case .speed: Player.shared.speed = newValue == 0.5 ? 1 : Float(0.7 + newValue * 0.6) } }
    }
    func text(_ v: Double) -> String { self == .speed ? (v == 0.5 ? "Normal" : String(format: "%.2f×", 0.7 + v * 0.6)) : v < 0.005 ? "Off" : v > 0.995 ? "Max" : "\(Int((v * 100).rounded()))%" }
}
/// A round glass button like the ones in Control Center, its name under it. Fills with purple while it is on.
struct ToolFace: View {
    let name: String; let icon: String; let on: Bool
    var level: Double? = nil  // how full the icon is drawn, for icons with waves
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: icon, variableValue: level).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace)).frame(width: 50, height: 50).toolGlass(on)
            Text(name).font(.caption2.weight(.semibold)).foregroundStyle(on ? Color.grape : .white.opacity(0.75)).lineLimit(1).fixedSize()
        }.frame(width: 56).contentShape(.rect)
    }
}
extension View { func toolGlass(_ on: Bool) -> some View { glassEffect(on ? .regular.tint(Color.grape.opacity(0.75)).interactive() : .regular.interactive(), in: .circle) } }
/// The icon on a small coloured tile, like the rows in Settings.
struct TileLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon.font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(width: 30, height: 30)
                .background(color.gradient, in: .rect(cornerRadius: 8, style: .continuous))
            configuration.title.foregroundStyle(.primary)
        }
    }
}
extension LabelStyle where Self == TileLabel { static func tile(_ c: Color) -> TileLabel { TileLabel(color: c) } }
/// A button that pops up its slider.
struct BoostButton: View {
    let kind: Boost
    @State private var amount = 0.0
    @State private var verb = 0.0
    @State private var sounds = Sounds.shared
    @State private var open = false
    var body: some View {
        Button { open = true } label: { ToolFace(name: kind.rawValue, icon: kind.icon, on: amount != kind.rest || verb > 0, level: kind == .volume ? 0.34 + amount * 0.66 : nil) }
        .buttonStyle(.plain)
        .accessibilityLabel(kind == .speed ? "Speed and reverb" : kind.rawValue + " boost").accessibilityValue(kind.text(amount))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 12) {
                if kind == .speed {
                    HStack(spacing: 8) { preset("Slowed", "tortoise.fill", 0.25, 0.55); preset("Normal", "music.note", 0.5, 0); preset("Sped Up", "hare.fill", 0.88, 0) }
                    BoostBar(kind: .speed, amount: $amount); BoostBar(kind: .reverb, amount: $verb)
                } else { BoostBar(kind: kind, amount: $amount) }
                SaveSound(amounts: [amount, verb])
            }.frame(width: 290).padding(16).presentationCompactAdaptation(.popover)
        }
        .onChange(of: sounds.turn) { withAnimation(.snappy) { amount = kind.value; if kind == .speed { verb = Boost.reverb.value } } }
        .onAppear {
            amount = kind.value; if kind == .speed { verb = Boost.reverb.value }
            #if DEBUG
            if UserDefaults.standard.string(forKey: "pop") == kind.rawValue { amount = 0.6; Task { try? await Task.sleep(for: .seconds(1)); open = true } }
            #endif
        }
    }
    private func preset(_ name: String, _ icon: String, _ v: Double, _ r: Double) -> some View {
        Button { withAnimation(.snappy) { amount = v; verb = r }; Boost.speed.value = v; Boost.reverb.value = r } label: {
            VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18, weight: .semibold)).frame(height: 22); Text(name).font(.caption.weight(.semibold)) }.frame(maxWidth: .infinity).frame(height: 58).background(amount == v && verb == r ? Color.grape.opacity(0.7) : .white.opacity(0.12), in: .rect(cornerRadius: 18, style: .continuous))
        }.buttonStyle(.plain).sensoryFeedback(.selection, trigger: amount == v)
    }
}
struct SleepButton: View {
    @State private var player = Player.shared
    var body: some View {
        let on = player.sleepAt != nil || player.sleepsAtEnd
        Menu {
            if on { Button("Turn Off", systemImage: "xmark") { player.sleep(minutes: nil) } }
            ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes", systemImage: "timer") { player.sleep(minutes: Double(m)) } }
            Button("End of this song", systemImage: "music.note") { player.sleepAfterSong() }
        } label: {
            TimelineView(.periodic(from: .now, by: 20)) { t in
                ToolFace(name: player.sleepAt.map { "\(max(1, Int(($0.timeIntervalSince(t.date) / 60).rounded(.up)))) min" } ?? "Sleep", icon: on ? "moon.zzz.fill" : "moon.fill", on: on)
            }
        }.accessibilityLabel("Sleep timer")
    }
}
/// Slides like the volume in Control Center: grab it anywhere, it follows your finger. At 0 the song is untouched.
struct BoostBar: View {
    let kind: Boost
    @Binding var amount: Double
    var tall: CGFloat = 52
    @State private var from: Double?
    @State private var wide: CGFloat = 1
    var body: some View {
        let held = from != nil
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.12))
            Rectangle().fill(LinearGradient(colors: [Color.grape.opacity(0.55), Color.grape.opacity(0.85)], startPoint: .leading, endPoint: .trailing)).frame(width: wide * amount)
            HStack {
                Label(kind.rawValue, systemImage: kind.icon).labelStyle(.titleAndIcon)
                Spacer()
                Text(kind.text(amount)).monospacedDigit().contentTransition(.numericText())
            }.font(.body.weight(.semibold)).padding(.horizontal, 18).shadow(color: .black.opacity(0.35), radius: 2)
        }
        .clipShape(.capsule).frame(height: held ? tall + 8 : tall).frame(height: tall + 8)
        .animation(.spring(response: 0.28, dampingFraction: 0.75), value: held)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = max(1, $0) }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            let start = from ?? amount
            from = start
            set(start + v.translation.width / wide)
        }.onEnded { _ in from = nil; if abs(amount - kind.rest) < 0.025 { set(kind.rest) }; Bass.shared.keep() })
        .onDisappear { Bass.shared.keep() }
        .sensoryFeedback(.selection, trigger: Int(amount * 20))
        .sensoryFeedback(.impact(weight: .heavy), trigger: amount >= 1) { _, n in n }
        .accessibilityElement().accessibilityLabel(kind.rawValue + " boost").accessibilityValue("\(Int(amount * 100)) percent")
        .accessibilityAdjustableAction { set(amount + ($0 == .increment ? 0.1 : -0.1)); Bass.shared.keep() }
    }
    private func set(_ v: Double) { amount = min(max(v, 0), 1); kind.value = amount }
}
struct Scrubber: View {
    @State private var player = Player.shared
    var body: some View {
        VStack(spacing: 4) {
            Slider(value: $player.time, in: 0...max(player.duration, 1)) { on in player.scrubbing = on; if !on { player.seek(player.time) } }
                .accessibilityLabel("Position").accessibilityValue(clock(player.time))
            HStack { Text(clock(player.time)); Spacer(); Text("-" + clock(player.duration - player.time)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
