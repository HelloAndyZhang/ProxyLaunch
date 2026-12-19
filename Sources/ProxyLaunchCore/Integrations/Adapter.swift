import Foundation

/// 普通应用不创建适配对象。诊断和启动共用同一份环境变量。
protocol AppAdapter: Sendable {
  func environment(for proxy: Proxy) -> [String: String]
  func diagnose(proxy: Proxy) -> LaunchResult
  func session(root: pid_t, process: ProcessService) -> SessionState
  var matchedMessage: String { get }
}

/// 静态指定内置适配，不需要注册表和动态加载。
enum AdapterLayer {
  static let appNames = CodexAdapter.appNames
  static let bundleIDs = CodexAdapter.bundleIDs
  static let environmentKeys = [CodexAdapter.nodeProxyKey]

  static func match(_ client: Client) -> (any AppAdapter)? {
    CodexAdapter.match(client)
  }
}
