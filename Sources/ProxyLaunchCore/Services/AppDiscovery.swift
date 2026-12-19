import AppKit

/// 统一处理扫描、手动添加和拖放，避免启动器把自身加入列表。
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
    return Client(app: app)
  }
  package static func discover() -> [Client] {
    let names = [
      "Claude", "Cursor", "Visual Studio Code", "Antigravity", "Google Chrome",
      "Windsurf", "Qoder", "Qoder CN", "Trae", "WorkBuddy", "DeepSeek Harness", "Zed",
    ]
    let dirs = [
      URL(fileURLWithPath: "/Applications"),
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]
    var urls = (AdapterLayer.appNames + names).flatMap { name in
      dirs.map { $0.appendingPathComponent(name + ".app") }
    }
    for id in AdapterLayer.bundleIDs {
      if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { urls.append(u) }
    }
    var seen = Set<String>()
    return urls.compactMap { find($0) }.filter { seen.insert($0.id).inserted }
  }
}
