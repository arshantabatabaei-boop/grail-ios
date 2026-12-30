import SwiftUI

/// Everything big enough to hit without looking for it. The screen stays on, and the sound comes up by itself.
struct CarView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var bass = 0.0
    @State private var loud = 0.0
    @State private var before: (song: String?, bass: Double, loud: Double)?
    @State private var ready = false
    @State private var sounds = Sounds.shared
    var body: some View {
        VStack(spacing: 26) {
            HStack {
                Button { dismiss() } label: { Label("Done", systemImage: "xmark").font(.title3.bold()).padding(.horizontal, 8).frame(height: 48) }.buttonStyle(.glass).buttonBorderShape(.capsule)
                Spacer()
                Route().frame(width: 60, height: 60).accessibilityLabel("AirPlay")
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                Text(player.item?.title ?? "Nothing playing").font(.system(size: 44, weight: .bold)).lineLimit(3).minimumScaleFactor(0.5)
                Text(player.item?.artist ?? "").font(.title).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }.multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 84)).contentTransition(.symbolEffect(.replace)).frame(maxWidth: .infinity).frame(height: 170)
                    .background(Color.grape.opacity(0.32), in: .rect(cornerRadius: 44, style: .continuous))
            }.accessibilityLabel(player.playing ? "Pause" : "Play")
            HStack(spacing: 16) {
                big("backward.fill", "Previous") { player.back() }
                big("forward.fill", "Next") { player.skip(1) }
            }
            if ready { VStack(spacing: 10) { BoostBar(kind: .bass, amount: $bass, tall: 66); BoostBar(kind: .volume, amount: $loud, tall: 66) } }
        }
        .buttonStyle(.plain).padding(.horizontal, 24).padding(.bottom, 14)
        .background { Backdrop() }
        .sensoryFeedback(.impact(weight: .medium), trigger: player.playing)
        .onChange(of: sounds.turn) { raise() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            before = (player.item?.id, Boost.bass.value, Boost.volume.value)
            raise(); ready = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let before, !sounds.usesSaved { Boost.bass.value = before.bass; Boost.volume.value = before.song == player.item?.id ? before.loud : 0; Bass.shared.keep() }
        }
    }
    private func raise() {
        if Boost.bass.value == 0 { Boost.bass.value = 0.4 }
        if Boost.volume.value == 0 { Boost.volume.value = 0.7 }
        bass = Boost.bass.value; loud = Boost.volume.value
    }
    private func big(_ icon: String, _ name: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.system(size: 52)).frame(maxWidth: .infinity).frame(height: 120).background(.white.opacity(0.1), in: .rect(cornerRadius: 38, style: .continuous)) }.accessibilityLabel(name)
    }
}
