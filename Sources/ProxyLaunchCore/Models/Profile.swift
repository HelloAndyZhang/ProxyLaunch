import Foundation

package struct Profile: Codable, Equatable, Identifiable {
  package let path: String
  package var id: String { path }
  package var autoPort = true
  package var manualPort = ""
  private var manualMode: LaunchMode?
  package var launchMode: LaunchMode {
    get { manualMode ?? .automatic }
    set { manualMode = newValue == .automatic ? nil : newValue }
  }
  init(_ c: Client) {
    path = c.id
  }
  package var client: Client? { AppDiscoveryService.find(URL(fileURLWithPath: path)) }
  package func proxy(
    for client: Client, systemPort: Int?, systemBypass: String = ProxyService.systemBypass
  ) -> Proxy? {
    guard let n = autoPort ? systemPort : Proxy.parse(manualPort) else { return nil }
    // 手动指定端口只改变代理地址，例外仍使用本次操作读取的系统配置。
    return Proxy(
      port: n, bypass: systemBypass, chromium: launchMode.usesChromium(for: client))
  }
}
