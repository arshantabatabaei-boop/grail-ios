// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ytcheck", platforms: [.macOS(.v13)], dependencies: [.package(url: "https://github.com/alexeichhorn/YouTubeKit", revision: "90a6270e62b6db94340e7bd4b09d1280e6ea8073")],
  targets: [.executableTarget(name: "ytcheck", dependencies: ["YouTubeKit"])])
