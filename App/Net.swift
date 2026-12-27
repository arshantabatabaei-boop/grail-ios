import Foundation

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
    static func data(_ url: URL) async throws -> Data {
        let (d, r) = try await session.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw Friendly("That link didn't open.") }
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
        return JSON(try JSONSerialization.jsonObject(with: try await session.data(for: r).0))
    }
}
