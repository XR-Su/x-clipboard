// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "XClipboard", platforms: [.macOS(.v13)], products: [.executable(name: "XClipboard", targets: ["XClipboard"])], targets: [.executableTarget(name: "XClipboard")])
