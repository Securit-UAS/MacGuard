// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MacGuard",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "MacGuard", targets: ["MacGuard"])],
    targets: [.executableTarget(name: "MacGuard", path: "Sources/MacGuard")]
)
