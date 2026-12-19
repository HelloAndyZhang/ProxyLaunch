import AppKit
import XCTest

@testable import ProxyLaunchCore

final class LiveNetworkTests: XCTestCase {
  func testCodexNetwork() throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["PROXYLAUNCH_LIVE"] == "1",
      "Set PROXYLAUNCH_LIVE=1 to run the live Codex check")
    let clients = CodexAdapter.bundleIDs.compactMap {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
    }.compactMap(AppDiscoveryService.find)
    let client = try XCTUnwrap(clients.first { AdapterLayer.match($0) != nil })
    let port = try XCTUnwrap(ProxyService.systemPort)
    let userSettings = try XCTUnwrap(UserDefaults(suiteName: "local.proxylaunch.desktop"))
    let profile =
      Library.load(userSettings).profiles.first { $0.id == client.id } ?? Profile(client)

    let proxy = try XCTUnwrap(profile.proxy(for: client, systemPort: port))
    let service = LaunchService(client: client, proxy: proxy)
    XCTAssertEqual(service.environment["NODE_USE_ENV_PROXY"], "1")
    let result = service.diagnose()
    guard case .success = result else { return XCTFail("联网诊断失败 \(result)") }
    if ProcessService.running(client) != nil {
      XCTAssertEqual(service.state(), .matched, "当前客户端的代理配置与启动器不一致")
    }
  }
}
