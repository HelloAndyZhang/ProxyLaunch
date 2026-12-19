// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "ProxyLaunch",
  platforms: [.macOS("13.3")],
  products: [.executable(name: "ProxyLaunch", targets: ["ProxyLaunch"])],
  targets: [
    .target(name: "ProxyLaunchCore"),
    .executableTarget(name: "ProxyLaunch", dependencies: ["ProxyLaunchCore"]),
    .testTarget(name: "ProxyLaunchCoreTests", dependencies: ["ProxyLaunchCore"]),
  ]
)
