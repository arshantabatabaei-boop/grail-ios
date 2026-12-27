import YouTubeKit
import Foundation
// The app's own lookup, run on the build Mac itself: tells a blocked network from a broken app.
do { print("HOST ok", try await YouTube(videoID: "TmhYz3YKIJ8", methods: [.local]).streams.count, "streams") } catch { print("HOST refused:", error) }
var r = URLRequest(url: URL(string: "https://www.youtube.com/watch?v=TmhYz3YKIJ8")!)
r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
let page = String(decoding: try await URLSession.shared.data(for: r).0, as: UTF8.self)
print("HOST bot check on page:", page.contains("LOGIN_REQUIRED") || page.contains("not a bot"))
