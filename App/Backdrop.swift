import SwiftUI

/// The background behind every screen: a still picture made for the song that plays, so it costs nothing while scrolling.
struct Backdrop: View {
    let url: URL?
    var dim = 0.0
    @State private var im: CGImage?
    private static let made: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 6; return c }()
    var body: some View {
        Color.night
            .overlay { if let im { Image(decorative: im, scale: 1).resizable().scaledToFill().opacity(1 - dim).id(ObjectIdentifier(im)).transition(.opacity) } }
            .clipped().ignoresSafeArea()
            .task(id: url) {
                let k = (url?.absoluteString ?? "none") as NSString
                if let h = Backdrop.made.object(forKey: k) { im = h; return }
                var c: CGImage?
                if let url { c = await PicCache.shared.get(url, 400) }
                if Task.isCancelled { return }  // skipped past already
                let g = await Task.detached(priority: .utility) { [c] in Room.draw(.liquid, c, w: 804, h: 1748, fx: 0.5, fy: 0.35) }.value
                guard let g else { return }
                Backdrop.made.setObject(g, forKey: k)
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.5)) { im = g } }
            }
            .accessibilityHidden(true)
    }
}
