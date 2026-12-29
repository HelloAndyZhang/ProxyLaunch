import Foundation

enum CuaProxy {
  static let proxyKeys = [
    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy",
    "NODE_USE_ENV_PROXY",
  ]

  // 只在内置插件版本唯一时写入，避免改动其他版本或符号链接指向的文件。
  private static func manifest(home: URL) throws -> URL {
    let root = home.resolvingSymlinksInPath()
      .appendingPathComponent("plugins/cache/openai-bundled/unified-computer-use")
    let versions = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    let files = versions.map { $0.appendingPathComponent(".mcp.json").standardizedFileURL }
      .filter { file in
        file.resolvingSymlinksInPath().path == file.path
          && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      }
    guard files.count == 1, let file = files.first else { throw CocoaError(.fileReadUnknown) }
    return file
  }

  static func apply(home: URL, app: URL) throws {
    let file = try manifest(home: home)
    guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 65536
    else { throw CocoaError(.fileReadTooLarge) }
    let original = try Data(contentsOf: file)
    guard var obj = try JSONSerialization.jsonObject(with: original) as? [String: Any],
      var servers = obj["mcpServers"] as? [String: Any],
      var server = servers["cua_repl"] as? [String: Any],
      let names = server["env_vars"] as? [String],
      server["command"] as? String
        == app.appendingPathComponent("Contents/Resources/cua_node/bin/node_repl").path,
      server["enabled"] as? Bool == true,
      let args = server["args"] as? [String], args.contains("--require-browser-access"),
      let env = server["env"] as? [String: String], proxyKeys.allSatisfy({ env[$0] == nil })
    else { throw CocoaError(.fileReadCorruptFile) }

    let missing = proxyKeys.filter { !names.contains($0) }
    guard !missing.isEmpty else { return }
    server["env_vars"] = names + missing
    servers["cua_repl"] = server
    obj["mcpServers"] = servers
    let updated = try JSONSerialization.data(
      withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])

    // 写入前确认客户端没有在准备期间替换清单。
    guard file.resolvingSymlinksInPath().path == file.path, try Data(contentsOf: file) == original
    else { throw CocoaError(.fileWriteUnknown) }
    try updated.write(to: file, options: .atomic)
  }
}

// config.toml 在注册 marketplace 时就会更新，早于客户端重建插件清单。
// 启动时只检查本次主进程的插件同步结果，既不订阅文件事件，也不记录日志内容。
struct CuaStartup {
  let since: Date
  let directories: Set<URL>

  init(
    since: Date,
    logs: URL = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs/com.openai.codex")
  ) {
    self.since = since
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy/MM/dd"
    directories = Set(
      [TimeZone.current, .gmt].map { zone in
        formatter.timeZone = zone
        return logs.appendingPathComponent(formatter.string(from: since))
      })
  }

  func ready(pid: pid_t) -> Bool {
    for directory in directories {
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
      for file in files ?? []
      where file.lastPathComponent.contains("-\(pid)-t0-")
        && file.pathExtension == "log"
      {
        guard let info = try? file.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey]),
          info.isRegularFile == true, let created = info.creationDate, created >= since,
          let handle = try? FileHandle(forReadingFrom: file)
        else { continue }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024 * 1024) else { continue }
        if Self.ready(in: data, now: Date()) { return true }
      }
    }
    return false
  }

  static func ready(in data: Data, now: Date) -> Bool {
    let prefix = " [bundled-plugins] bundled_plugins_reconcile_"
    let completed = prefix + "completed "
    guard data.range(of: Data(completed.utf8)) != nil else { return false }
    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
    guard
      let startup = lines.lastIndex(where: {
        $0.contains(completed) && $0.contains("reason=startup")
      })
    else { return false }

    // 窗口获得焦点时，客户端可能在启动同步后再次重写插件清单。
    // 这轮同步内部也会选择运行路径，必须先等它完成。
    let later = lines.suffix(from: startup + 1)
    if let focus = later.last(where: { $0.contains(prefix) && $0.contains("reason=focus") }) {
      return focus.contains(completed)
    }
    if later.contains(where: {
      $0.contains(" [BrowserUseThreadConfig] browser_use_runtime_paths_selected ")
    }) {
      return true
    }

    // 没有打开会话时可能没有运行路径日志。只在这个分支为排队的焦点同步预留 3 秒。
    let timestamp = lines[startup].prefix { $0 != " " }
    let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    guard let end = try? format.parse(String(timestamp)) else { return false }
    return now.timeIntervalSince(end) >= 3
  }
}
