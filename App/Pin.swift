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

    struct Lane: Hashable { var q: String; var scope: String; var bm: String }
    /// Pictures for these words, or the next ones when `next` says where the last search stopped.
    func find(_ qs: [String], next: [Lane] = []) async -> (found: [Found], next: [Lane]) {
        await check()
        await open()
        guard ready, let quiet else { return ([], next) }
        let js = """
        const why=[];const big=p=>p.images?.orig||p.images?.['736x'];
        const page=async l=>{const scope=l.scope=='my_pins'?'my_pins':'pins',o={query:l.q,scope,page_size:25};if(l.bm)o.bookmarks=[l.bm];
          const r=await fetch('/resource/BaseSearchResource/get/?source_url='+encodeURIComponent('/search/'+scope+'/?q='+l.q)+'&data='+encodeURIComponent(JSON.stringify({options:o,context:{}})),{headers:{'X-Requested-With':'XMLHttpRequest','X-Pinterest-PWS-Handler':'www/search/[scope].js'},signal:AbortSignal.timeout(9000)});
          if(!r.ok){why.push(scope+' '+r.status);return{l:{q:l.q,scope,bm:''},pins:[]}}const a=(await r.json()).resource_response||{},bm=typeof a.bookmark=='string'&&a.bookmark!='-end-'?a.bookmark:'';
          return{l:{q:l.q,scope,bm},pins:(a.data?.results||[]).filter(p=>p.type=='pin'&&big(p)?.width>=400).map(p=>({full:big(p).url,thumb:(p.images['474x']||p.images['236x']||big(p)).url,r:big(p).width/big(p).height,like:String(p.auto_alt_text||p.seo_alt_text||p.grid_title||p.title||'').slice(0,110),label:String(p.grid_title||p.title||'').slice(0,120),mine:scope=='my_pins'}))}};
        // Phones get only a few pictures per answer, so ask up to four times.
        const one=async l=>{let pins=[];for(let k=0;k<4&&pins.length<20;k++){try{const r=await page(l);l=r.l;pins=pins.concat(r.pins)}catch(e){why.push(l.scope+' '+e);break}if(!l.bm)break}return{l,pins}};
        const lanes=next.length?next:[...(on?qs.map(q=>({q,scope:'my_pins'})):[]),...qs.map(q=>({q,scope:'pins'}))];
        const all=await Promise.all(lanes.map(one)),seen=new Set,out=[];
        for(const part of[all.filter(x=>x.l.scope=='my_pins'),all.filter(x=>x.l.scope!='my_pins')])for(let i=0;i<30;i++)for(const x of part){const p=x.pins[i];if(p&&!seen.has(p.full)&&p.full.startsWith('https://i.pinimg.com/')&&p.thumb.startsWith('https://i.pinimg.com/')){seen.add(p.full);out.push(p)}}
        return JSON.stringify({pins:out,why:why.join(', ')+' '+location.host,next:all.map(x=>x.l).filter(l=>l.bm)})
        """
        do {
            let r = try await quiet.callAsyncJavaScript(js, arguments: ["qs": qs.map { String($0.prefix(120)) }, "next": next.map { ["q": $0.q, "scope": $0.scope, "bm": $0.bm] }, "on": on], in: nil, contentWorld: .page)
            guard let s = r as? String else { return ([], next) }
            let j = JSON(try JSONSerialization.jsonObject(with: Data(s.utf8)))
            let out: [Found] = j["pins"].array.compactMap { p in
                guard let f = p["full"].string.flatMap(URL.init), let t = p["thumb"].string.flatMap(URL.init) else { return nil }
                let name = p["label"].string ?? ""
                return Found(id: f.absoluteString, label: name.isEmpty ? "From Pinterest" : name, full: f, thumb: t, group: p["mine"].double == 1 ? "Saved" : "Pinterest", r: p["r"].double ?? 1, like: p["like"].string ?? "")
            }
            if out.isEmpty { Log.add("pinterest nothing: \(j["why"].string ?? "")", bad: true) }
            return (out, j["next"].array.compactMap { l in l["q"].string.map { Lane(q: $0, scope: l["scope"].string ?? "pins", bm: l["bm"].string ?? "") } })
        } catch { ready = false; Log.add("pinterest page: \((error as NSError).domain) \((error as NSError).code)", bad: true); return ([], next) }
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
    func webView(_ v: WKWebView, didFail n: WKNavigation!, withError e: Error) { Log.add("pinterest didn't open: \((e as NSError).code)", bad: true); done(false) }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { Log.add("pinterest didn't open: \((e as NSError).code)", bad: true); done(false) }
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
