import AVFoundation
import MediaPlayer
import SwiftUI

@MainActor @Observable final class Player {
    static let shared = Player()
    struct Item: Equatable {
        var id: String
        var title: String
        var artist: String
        var cover: URL?
        var preview = false
    }
    private(set) var item: Item?
    private(set) var playing = false
    private(set) var loading = false
    private(set) var duration = 0.0
    var time = 0.0
    var scrubbing = false
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var fetching = false  // YouTube is still answering, so there is nothing to play yet
    @ObservationIgnored private var broke: Any?
    @ObservationIgnored private var clip = false
    @ObservationIgnored private var stuck = false
    @ObservationIgnored private var clipEnds = Double.infinity
    @ObservationIgnored private var full: URL?
    @ObservationIgnored private var failed: Error?
    @ObservationIgnored private let av = AVPlayer.silentInTests()
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var load: Task<Void, Never>?
    @ObservationIgnored private var bag: [Any] = []

    init() {
        av.allowsExternalPlayback = false
        bag.append(av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { guard let self else { return }; self.doze(); guard !self.scrubbing, !self.seeking, self.playing else { return }; if self.clip, t.seconds >= self.clipEnds { self.beyond(t.seconds) } else { self.time = t.seconds } }
        })
        bag.append(av.observe(\.timeControlStatus) { [weak self] p, _ in
            let s = p.timeControlStatus
            Task { @MainActor in guard let self else { return }; self.playing = s != .paused; self.loading = self.fetching || s == .waitingToPlayAtSpecifiedRate; self.tell() }
        })
        let n = NotificationCenter.default
        bag.append(n.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] m in
            let ended = m.object as? AVPlayerItem
            MainActor.assumeIsolated { guard let self, ended === self.av.currentItem else { return }; if self.clip { self.beyond(self.time) } else if self.item?.preview == true { self.stop() } else if self.sleepsAtEnd { self.sleepsAtEnd = false; self.av.pause(); self.seek(0) } else if self.repeats { self.seek(0); self.av.play() } else { self.skip(1, wrap: false) } }
        })
        bag.append(n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] m in
            let i = m.userInfo
            guard i?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue,
                  AVAudioSession.InterruptionOptions(rawValue: i?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume) else { return }
            MainActor.assumeIsolated { self?.av.play() }
        })
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.av.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.av.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.skip(1) }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.back() }; return .success }
        // Siri, cars and headphones can use this. The lock screen's own player has no place for it on iOS 26.
        c.changeRepeatModeCommand.currentRepeatType = repeats ? .one : .off
        c.changeRepeatModeCommand.addTarget { [weak self] e in
            guard let t = (e as? MPChangeRepeatModeCommandEvent)?.repeatType else { return .commandFailed }
            MainActor.assumeIsolated { self?.repeats = t != .off }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(t) }
            return .success
        }
    }
    /// Every song goes through the bass control, so dragging it is heard at once.
    private func fresh(_ u: URL) -> AVPlayerItem { let i = AVPlayerItem(url: u); i.audioTimePitchAlgorithm = .varispeed; Task { await Bass.attach(to: i) }; return i }
    /// 0.7 to 1.3. The voice gets deeper or higher with it, like a record.
    /// The name follows the sound, on the screen and on the lock screen.
    func relabel() {
        guard let i = item, !i.preview, let s = Library.shared.songs.first(where: { $0.id == i.id }), i.title != s.label else { return }
        item?.title = s.label; tell()
    }
    /// Asks the player itself whether it runs: `playing` lags a moment behind a pause.
    var speed: Float = 1 { didSet { guard speed != oldValue else { return }; av.defaultRate = speed; if av.rate != 0 { av.rate = speed; tell() } } }
    /// The same song again when it ends. Next still goes to the next one.
    var repeats = UserDefaults.standard.bool(forKey: "repeats") { didSet { UserDefaults.standard.set(repeats, forKey: "repeats"); MPRemoteCommandCenter.shared().changeRepeatModeCommand.currentRepeatType = repeats ? .one : .off } }
    /// When the music fades out by itself.
    private(set) var sleepAt: Date?
    private(set) var sleepsAtEnd = false
    func sleep(minutes: Double?) { sleepAt = minutes.map { Date().addingTimeInterval($0 * 60) }; sleepsAtEnd = false; av.volume = 1 }
    func sleepAfterSong() { sleep(minutes: nil); sleepsAtEnd = true }
    private func doze() {
        guard let left = sleepAt?.timeIntervalSinceNow else { return }
        if left < -2 { sleep(minutes: nil) }  // it ran out while paused, and someone pressed play again
        else if left <= 0 { av.pause(); sleep(minutes: nil) }
        else { av.volume = Float(min(1, left / 15)) }
    }
    private func start(_ u: URL) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        seeking = false
        av.replaceCurrentItem(with: fresh(u))
        av.play()
    }
    func play(_ s: Song, in list: [Song]) {
        if item?.id == s.id { toggle(); return }
        order = list.map(\.id)
        go(s)
    }
    private func go(_ s: Song) {
        let l = Library.shared
        guard let u = l.url(s) else { return }
        load?.cancel(); forget()
        item = Item(id: s.id, title: s.label, artist: s.artist, cover: l.cover(s))
        time = 0; duration = s.duration
        Sounds.shared.tune(s.id)
        start(u); tell()
    }
    func preview(_ v: Video) {
        if item?.id == v.id { toggle(); return }
        // The old song has to leave the player, or pressing play while this one loads would bring it back.
        load?.cancel(); av.pause(); av.replaceCurrentItem(with: nil); Sounds.shared.tune(v.id); forget(); fetching = true; clipEnds = .infinity
        order = []; time = 0; duration = 0; loading = true
        item = Item(id: v.id, title: v.title, artist: "Preview from YouTube", cover: v.thumb, preview: true)
        load = Task {
            // Both at once: the beginning plays within a second, and the whole song takes over when that runs out.
            async let start0 = opening(v.id)
            async let whole = source(v.id)
            if let c = await start0, !Task.isCancelled, item?.id == v.id {
                fetching = false; clip = true
                start(c)
                clipEnds = await Player.heard(c)
                duration = max(duration, v.seconds); tell()
            }
            do {
                let u = try await whole
                if Task.isCancelled { return }
                if clip { full = u; if stuck { takeOver(at: time) } } else { fetching = false; start(u); watch(v) }
                if let d = try? await AVURLAsset(url: u).load(.duration).seconds, d.isFinite, !Task.isCancelled { duration = d; tell() }
            } catch { if !Task.isCancelled { if clip, !stuck { failed = error } else { fail(v, error) } } }
        }
    }
    /// How much of the opening is really there. The file says it is longer than that.
    private nonisolated static func heard(_ u: URL) async -> Double {
        guard let a = try? AVAudioFile(forReading: u) else {
            let t = AVURLAsset(url: u); let n = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let r = (try? await t.loadTracks(withMediaType: .audio).first?.load(.estimatedDataRate)).flatMap { $0 } ?? 128_000
            return max(5, Double(n) * 8 / Double(max(r, 64_000)) - 3)
        }
        return max(5, min(Double(a.length) / a.processingFormat.sampleRate, Double((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 17_000) - 2)
    }
    private func takeOver(at t: Double) {
        guard clip, let u = full, let i = item else { return }
        clip = false; stuck = false; full = nil; fetching = false
        start(u); seek(t)
        watch(Video(id: i.id, title: i.title, channel: "", length: ""))
    }
    /// The opening has run out, or someone jumped past it.
    private func beyond(_ t: Double) {
        time = t
        if full != nil { takeOver(at: t) }
        else if let e = failed, let i = item { fail(Video(id: i.id, title: i.title, channel: "", length: ""), e) }
        else { stuck = true; fetching = true; loading = true; av.pause() }
    }
    private func forget() { fetching = false; broke = nil; clip = false; stuck = false; full = nil; failed = nil }
    /// Where a preview's sound comes from. The checks put a file here instead of YouTube.
    @ObservationIgnored var source: (String) async throws -> URL = Tube.sound
    @ObservationIgnored var opening: (String) async -> URL? = Tube.clip
    private func fail(_ v: Video, _ e: Error?) {
        guard item?.id == v.id else { return }
        Log.add("preview \(v.id) \(e.map { "\($0)" } ?? "no reason")", bad: true)
        Library.shared.alert = "The preview of “\(v.title)” didn't play. " + (e?.localizedDescription ?? "Try another upload of it.")
        stop()
    }
    /// The address can be fine and the sound still refused, which AVPlayer keeps to itself.
    private func watch(_ v: Video) {
        broke = av.currentItem?.observe(\.status) { [weak self] i, _ in
            guard i.status == .failed else { return }
            let e = i.error
            Task { @MainActor in self?.fail(v, e) }
        }
    }
    func toggle() { if fetching { return }; playing ? av.pause() : av.play() }
    func pause() { av.pause() }
    func stop() { load?.cancel(); forget(); av.pause(); av.replaceCurrentItem(with: nil); item = nil; Sounds.shared.tune(nil); loading = false; MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    func seek(_ t: Double) { if clip, t >= clipEnds { beyond(t); return }; time = t; seeking = true; av.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in Task { @MainActor in guard done else { return }; self?.seeking = false; self?.tell() } } }
    func back() { if time > 3 { seek(0) } else { skip(-1) } }
    func skip(_ n: Int, wrap: Bool = true) {
        let l = Library.shared.songs
        guard let id = item?.id, let i = order.firstIndex(of: id), !order.isEmpty else { return }
        var k = i
        for _ in order {
            k += n
            if !order.indices.contains(k) { if !wrap { av.pause(); seek(0); return }; k = (k + order.count) % order.count }
            if let s = l.first(where: { $0.id == order[k] }) { go(s); return }
        }
    }
    /// The song was saved under a new file name: keep playing from the same spot.
    func moved(_ s: Song) {
        guard item?.id == s.id, let u = Library.shared.url(s) else { return }
        let t = min(time, max(0, s.duration - 1)), on = playing
        item = Item(id: s.id, title: s.label, artist: s.artist, cover: Library.shared.cover(s)); duration = s.duration
        av.replaceCurrentItem(with: fresh(u)); seek(t)
        if on { av.play() }
        tell()
    }
    func gone(_ id: String) { if item?.id == id { stop() } }
    private func tell() {
        guard let item else { return }
        var i: [String: Any] = [MPMediaItemPropertyTitle: item.title, MPMediaItemPropertyArtist: item.artist, MPMediaItemPropertyPlaybackDuration: duration,
                                MPNowPlayingInfoPropertyElapsedPlaybackTime: av.currentTime().seconds.isFinite ? av.currentTime().seconds : 0, MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(speed) : 0.0]
        if let a = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork], shown == item.cover { i[MPMediaItemPropertyArtwork] = a }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = i
        guard shown != item.cover, let c = item.cover else { return }
        shown = c
        Task {
            guard let im = await PicCache.shared.get(c, 900), self.item?.cover == c else { return }
            let ui = UIImage(cgImage: im)
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: ui.size) { @Sendable _ in ui }
        }
    }
    @ObservationIgnored private var shown: URL?
}

extension AVPlayer {
    /// The simulator plays through the Mac's speakers, so it stays muted there. On a phone this is a normal player.
    static func silentInTests() -> AVPlayer {
        let p = AVPlayer()
        #if targetEnvironment(simulator)
        p.isMuted = true
        #endif
        return p
    }
}
