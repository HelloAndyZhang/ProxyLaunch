import Foundation

/// 应用以实际安装路径区分，同名应用可以保存在不同位置。
package struct Client: Equatable, Identifiable, Sendable {
  package let app: URL
  package var id: String { app.path }
  package var name: String { app.deletingPathExtension().lastPathComponent }
  package var supportsCodexProxy: Bool { CodexAdapter.match(self) != nil }
  let bundleID: String?
}
