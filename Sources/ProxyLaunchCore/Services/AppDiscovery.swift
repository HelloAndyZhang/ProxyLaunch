import Foundation

/// 校验手动选择、拖入或已保存的应用路径，避免启动器把自身加入列表。
package enum AppDiscoveryService {
  package static func find(_ url: URL) -> Client? {
    let app = url.standardizedFileURL.resolvingSymlinksInPath()
    guard app.isFileURL, app.pathExtension.lowercased() == "app",
      let bundle = Bundle(url: app),
      let exe = bundle.executableURL?.resolvingSymlinksInPath(),
      exe.path.hasPrefix(app.path + "/Contents/"),
      FileManager.default.isExecutableFile(atPath: exe.path),
      bundle.bundleIdentifier != "local.proxylaunch.desktop", app.path != Bundle.main.bundleURL.path
    else { return nil }
    return Client(app: app, bundleID: bundle.bundleIdentifier)
  }
}
