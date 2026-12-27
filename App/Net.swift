import CryptoKit
import Foundation
import Network
import SwiftUI

struct Friendly: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

/// JSON you can walk through without a type for every answer.
struct JSON {
    let v: Any?
    init(_ v: Any?) { self.v = v }
    subscript(k: String) -> JSON { JSON((v as? [String: Any])?[k]) }
    subscript(i: Int) -> JSON { let a = v as? [Any]; return JSON(a.flatMap { $0.indices.contains(i) ? $0[i] : nil }) }
    var string: String? { v as? String }
    var double: Double? { (v as? NSNumber)?.doubleValue }
    var array: [JSON] { (v as? [Any])?.map(JSON.init) ?? [] }
    /// Every value stored under this key, however deep.
    func all(_ key: String) -> [JSON] {
        var out: [JSON] = []
        func walk(_ x: Any?) {
            if let d = x as? [String: Any] {
                if let hit = d[key] { out.append(JSON(hit)) } else { d.keys.sorted().forEach { walk(d[$0]) } }
            } else if let a = x as? [Any] { a.forEach(walk) }
        }
        walk(v)
        return out
    }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 80 << 20)
        return URLSession(configuration: c)
    }()
    /// Why the last request never got through, or nil once one does. The screens show it instead of an empty list.
    nonisolated(unsafe) private(set) static var down: String?
    private static let watch: NWPathMonitor = { let m = NWPathMonitor(); m.start(queue: .global(qos: .utility)); return m }()
    static func begin() { _ = watch }

    static func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        let host = r.url?.host() ?? ""
        var go = r, n = 0
        while true {
            n += 1
            // A stalled connection rarely recovers, so give up early and ask again on a new one.
            go.timeoutInterval = n < 3 ? 8 : 20
            let t0 = Date(), took = Took()
            do {
                let (d, a) = try await session.data(for: go, delegate: took)
                let http = a as? HTTPURLResponse
                down = nil
                Log.add("\(host) \(http?.statusCode ?? 0) \(d.count / 1024)KB \(Log.secs(t0)) try \(n) \(took.how)", bad: (http?.statusCode ?? 200) >= 400 || Date().timeIntervalSince(t0) > 3)
                return (d, http)
            } catch let e as URLError where e.code != .cancelled {
                Log.add("\(host) error \(e.code.rawValue) \(Log.secs(t0)) try \(n) path \(watch.currentPath.status) \(watch.currentPath.unsatisfiedReason) \(took.how)", bad: true)
                if n < 3, [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost, .secureConnectionFailed].contains(e.code) { continue }
                let t = explain(e, host)
                down = t
                throw Friendly(t)
            }
        }
    }
    static func explain(_ e: URLError, _ host: String) -> String {
        let p = watch.currentPath, code = "(\(host), error \(e.code.rawValue))"
        if p.status != .satisfied {
            switch p.unsatisfiedReason {
            case .cellularDenied: return "Mobile data is turned off for Grail. Turn it on in Settings, under Apps > Grail. \(code)"
            case .wifiDenied: return "Your iPhone is not letting Grail use Wi-Fi. Allow it in Settings, under Apps > Grail > Wireless Data. \(code)"
            default: break
            }
        }
        switch e.code {
        case .notConnectedToInternet, .dataNotAllowed: return "Your iPhone says Grail has no internet. Check Settings, under Apps > Grail. \(code)"
        case .timedOut: return "The answer took too long. Try again. \(code)"
        case .networkConnectionLost: return "The connection dropped. Try again. \(code)"
        default: return "\(e.localizedDescription) \(code)"
        }
    }
    static func data(_ url: URL) async throws -> Data {
        let (d, r) = try await send(URLRequest(url: url))
        guard r?.statusCode ?? 200 < 400 else { throw Friendly("\(url.host() ?? "That site") refused (\(r?.statusCode ?? 0)).") }
        return d
    }
    static func json(_ url: String, _ q: [String: String]) async throws -> JSON {
        var c = URLComponents(string: url)!
        c.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return JSON(try JSONSerialization.jsonObject(with: try await data(c.url!)))
    }
    static func post(_ url: String, _ body: [String: Any]) async throws -> JSON {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, a) = try await send(r)
        guard a?.statusCode ?? 200 < 400 else { throw Friendly("\(r.url?.host() ?? "That site") refused (\(a?.statusCode ?? 0)).") }
        return JSON(try JSONSerialization.jsonObject(with: d))
    }
}

struct SettingsButton: View {
    @Environment(\.openURL) private var open
    var body: some View { Button("Open Settings", systemImage: "gear") { if let u = URL(string: UIApplication.openSettingsURLString) { open(u) } } }
}

/// The hidden note in every song file. The Mac app reads and writes the same one, so each knows the other's edits.
struct Note: Equatable {
    var at = 0
    var hand = false
    var cut = false
    var was: [String] = []
    static func mark(_ file: String) -> String {
        Insecure.SHA1.hash(data: Data(file.precomposedStringWithCanonicalMapping.lowercased().utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
    }
    var text: String { "grail1 at=\(at) hand=\(hand ? 1 : 0) cut=\(cut ? 1 : 0) was=\(was.suffix(40).joined(separator: ","))" }
    init(at: Int = 0, hand: Bool = false, cut: Bool = false, was: [String] = []) { self.at = at; self.hand = hand; self.cut = cut; self.was = was }
    init?(_ s: String) {
        let p = s.split(separator: " ").map(String.init)
        guard p.first == "grail1" else { return nil }
        for x in p.dropFirst() {
            let k = x.split(separator: "=", maxSplits: 1).map(String.init), v = k.count > 1 ? k[1] : ""
            switch k[0] {
            case "at": at = Int(v) ?? 0
            case "hand": hand = v == "1"
            case "cut": cut = v == "1"
            case "was": was = v.split(separator: ",").map(String.init)
            default: break
            }
        }
    }
}

private final class Took: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var how = ""
    func urlSession(_ s: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
        guard let t = m.transactionMetrics.last else { return }
        how = "\(t.networkProtocolName ?? "-") \(t.isReusedConnection ? "reused" : "new")\(t.isCellular ? " mobile" : "")"
    }
}

/// The last slow or failed requests, in Files > Grail > Network log.txt. Only site names, never what was searched for.
enum Log {
    private static let q = DispatchQueue(label: "log", qos: .utility)
    nonisolated(unsafe) private static var lines: [String]?
    private static let file = URL.documentsDirectory.appending(path: "Network log.txt")
    static func secs(_ t: Date) -> String { String(format: "%.1fs", Date().timeIntervalSince(t)) }
    static func add(_ s: String, bad: Bool) {
        guard bad else { return }
        let line = "\(Date().formatted(.iso8601)) \(s)"
        q.async {
            var l = lines ?? ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            l.append(line); l = l.suffix(200)
            lines = l
            try? l.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
