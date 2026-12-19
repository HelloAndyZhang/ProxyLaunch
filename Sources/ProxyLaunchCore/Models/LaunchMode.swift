package enum LaunchMode: String, Codable {
  case automatic, environment, chromium

  // 按浏览器标识识别，避免给所有 Electron 应用传入浏览器参数。
  static func usesBrowserFlags(bundleID: String?) -> Bool {
    switch bundleID {
    case "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "org.chromium.Chromium":
      return true
    default:
      return false
    }
  }

  package func usesChromium(for client: Client?) -> Bool {
    switch self {
    case .automatic:
      guard let client else { return false }
      // 带 Codex 的桌面客户端还需要为内置浏览器传入 Chromium 代理参数。
      return Self.usesBrowserFlags(bundleID: client.bundleID) || CodexAdapter.match(client) != nil
    case .environment: return false
    case .chromium: return true
    }
  }
}
