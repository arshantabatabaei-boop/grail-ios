import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Binding var open: Bool
    @State private var player = Player.shared
    var body: some View {
        HStack(spacing: 12) {
            Button { open = true } label: {
                HStack(spacing: 10) {
                    Cover(url: player.item?.cover, size: 32, radius: 6)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.item?.title ?? "").font(.subheadline.weight(.medium))
                        Text(player.item?.artist ?? "").font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityHint("Opens the player")
            PlayButton(size: 20).frame(width: 36, height: 40)
            if player.item?.preview == true { Button("Stop", systemImage: "xmark") { player.stop() }.labelStyle(.iconOnly) }
            else { Button("Next", systemImage: "forward.fill") { player.skip(1) }.labelStyle(.iconOnly) }
        }
        .buttonStyle(.plain).padding(.horizontal, 14)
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
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .secondaryLabel; v.activeTintColor = UIColor(Color.grape); return v }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

struct NowPlaying: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var player = Player.shared
    @State private var edit: Song?
    var body: some View {
        let song = Library.shared.songs.first { $0.id == player.item?.id }
        GeometryReader { g in
            let side = min(g.size.width - 72, g.size.height * 0.42)
            VStack(spacing: 0) {
                Spacer(minLength: side * 0.24)
                ZStack {
                    Record().frame(width: side * 0.94, height: side * 0.94).offset(y: player.playing ? -side * 0.27 : -side * 0.04)
                        .animation(still ? nil : .spring(response: 0.7, dampingFraction: 0.78), value: player.playing)
                    Cover(url: player.item?.cover, size: side, radius: 14, px: 1200).shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                }
                Spacer(minLength: 24)
                VStack(spacing: 22) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(player.item?.title ?? "").font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
                            Text(player.item?.artist ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        if let song { Button("Edit", systemImage: "pencil") { edit = song }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large) }
                    }
                    Scrubber()
                    HStack {
                        Button { player.back() } label: { Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 64, height: 60) }.accessibilityLabel("Previous")
                        Spacer(); PlayButton(size: 46).frame(width: 72, height: 72); Spacer()
                        Button { player.skip(1) } label: { Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 64, height: 60) }.accessibilityLabel("Next")
                    }.buttonStyle(.plain).padding(.horizontal, 18)
                    Route().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
                }.padding(.horizontal, 30)
                Spacer(minLength: 8)
            }.frame(width: g.size.width)
        }
        .background { Backdrop(url: player.item?.cover) }
        .overlay(alignment: .topLeading) { Button("Close", systemImage: "chevron.down") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).padding(.leading, 18) }
        .sheet(item: $edit) { EditView(song: $0) }
    }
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
