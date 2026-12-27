import SwiftUI
import WebKit

/// Searches Pinterest as the user. They log in on Pinterest's own page: Grail never sees the password,
/// and iOS keeps the login inside this app.
@MainActor @Observable final class Pin: NSObject, WKNavigationDelegate {
    static let shared = Pin()
    private(set) var on = false
    @ObservationIgnored private var quiet: WKWebView?  // a nearly empty Pinterest page that searches are sent from
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    private static var jar: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }

    static func mine(_ c: HTTPCookie) -> Bool { let d = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain; return d == "pinterest.com" || d.hasSuffix(".pinterest.com") }
    @discardableResult func check() async -> Bool {
        on = await Pin.jar.allCookies().contains { Pin.mine($0) && $0.name == "_auth" && $0.value == "1" }
        return on
    }
    func leave() async {
        for c in await Pin.jar.allCookies() where Pin.mine(c) { await Pin.jar.deleteCookie(c) }
        await check()
    }

    func find(_ qs: [String]) async -> [Found] {
        await check()
        await open()
        guard ready, let quiet else { return [] }
        let js = """
        const one=async(q,scope)=>{try{const d={options:{query:q,scope,page_size:25},context:{}};
          const r=await fetch('/resource/BaseSearchResource/get/?source_url='+encodeURIComponent('/search/'+scope+'/?q='+q)+'&data='+encodeURIComponent(JSON.stringify(d)),{headers:{'X-Requested-With':'XMLHttpRequest','X-Pinterest-PWS-Handler':'www/search/[scope].js'},signal:AbortSignal.timeout(9000)});
          if(!r.ok)return[];return((await r.json()).resource_response?.data?.results||[]).filter(p=>p.type=='pin'&&p.images?.orig?.width>=400).map(p=>({full:p.images.orig.url,thumb:(p.images['474x']||p.images['236x']||p.images.orig).url,label:String(p.grid_title||p.title||'').slice(0,120),mine:scope=='my_pins'}))}catch(e){return[]}};
        const all=await Promise.all([...(on?qs.map(q=>one(q,'my_pins')):[]),...qs.map(q=>one(q,'pins'))]);const seen=new Set,out=[],mine=all.filter(l=>l[0]?.mine),rest=all.filter(l=>!l[0]?.mine);
        for(const lanes of[mine,rest])for(let i=0;i<30;i++)for(const l of lanes)if(l[i]&&!seen.has(l[i].full)&&l[i].full.startsWith('https://i.pinimg.com/')&&l[i].thumb.startsWith('https://i.pinimg.com/')){seen.add(l[i].full);out.push(l[i])}
        return JSON.stringify(out.slice(0,60))
        """
        guard let s = try? await quiet.callAsyncJavaScript(js, arguments: ["qs": qs.map { String($0.prefix(120)) }, "on": on], in: nil, contentWorld: .page) as? String,
              let a = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else { ready = false; return [] }
        return JSON(a).array.compactMap { p in
            guard let f = p["full"].string.flatMap(URL.init), let t = p["thumb"].string.flatMap(URL.init) else { return nil }
            return Found(id: f.absoluteString, label: p["label"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "From Pinterest", full: f, thumb: t, group: p["mine"].double == 1 ? "Saved" : "Pinterest")
        }
    }
    private func open() async {
        if ready { return }
        await withCheckedContinuation { c in
            waiting.append(c)
            guard waiting.count == 1 else { return }
            let w = quiet ?? WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
            w.navigationDelegate = self
            quiet = w
            w.load(URLRequest(url: URL(string: "https://www.pinterest.com/robots.txt")!, timeoutInterval: 12))
        }
    }
    private func done(_ ok: Bool) { ready = ok; let w = waiting; waiting = []; w.forEach { $0.resume() } }
    func webView(_ v: WKWebView, didFinish n: WKNavigation!) { done(true) }
    func webView(_ v: WKWebView, didFail n: WKNavigation!, withError e: Error) { done(false) }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { done(false) }
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { quiet = nil; done(false) }
}

struct PinLogin: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PinPage { dismiss() }.ignoresSafeArea(edges: .bottom)
                .navigationTitle("Pinterest").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }
}
private struct PinPage: UIViewRepresentable {
    let finished: () -> Void
    func makeCoordinator() -> Guide { Guide(finished) }
    func makeUIView(context: Context) -> WKWebView {
        let v = WKWebView(frame: .zero)
        v.uiDelegate = context.coordinator; v.navigationDelegate = context.coordinator
        v.load(URLRequest(url: URL(string: "https://www.pinterest.com/login/")!))
        WKWebsiteDataStore.default().httpCookieStore.add(context.coordinator)
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
    static func dismantleUIView(_ v: WKWebView, coordinator: Guide) { WKWebsiteDataStore.default().httpCookieStore.remove(coordinator); v.stopLoading() }

    final class Guide: NSObject, WKUIDelegate, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let finished: () -> Void
        private var over = false
        init(_ f: @escaping () -> Void) { finished = f }
        func cookiesDidChange(in s: WKHTTPCookieStore) { Task { @MainActor in if await Pin.shared.check(), !self.over { self.over = true; self.finished() } } }
        // Pages that want a window of their own open on top, and close themselves.
        func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
            let p = WKWebView(frame: v.bounds, configuration: c)
            p.autoresizingMask = [.flexibleWidth, .flexibleHeight]; p.uiDelegate = self; p.navigationDelegate = self
            v.addSubview(p)
            return p
        }
        func webViewDidClose(_ v: WKWebView) { v.removeFromSuperview() }
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler d: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            d(["https", "about"].contains(a.request.url?.scheme ?? "") ? .allow : .cancel)
        }
    }
}
