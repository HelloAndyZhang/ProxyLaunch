import Foundation

/// 将客户端识别、额外环境变量和会话检查放在同一处，避免普通应用触发联网诊断。
struct CodexAdapter: AppAdapter {
  static let bundleIDs = ["com.openai.codex", "com.openai.chat"]
  static let nodeProxyKey = "NODE_USE_ENV_PROXY"
  let app: URL
  let cli: URL

  // durable 的 Node.js WebSocket 需要显式启用环境代理，仅传 HTTP_PROXY 不够。
  func environment(for proxy: Proxy) -> [String: String] {
    var env = proxy.env
    env[Self.nodeProxyKey] = "1"
    return env
  }

  static let defaultHome =
    ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
  var home = Self.defaultHome

  func configureCua() -> Bool {
    do {
      try CuaProxy.apply(home: home, app: app)
      return true
    } catch {
      return false
    }
  }

  static func match(_ client: Client) -> CodexAdapter? {
    guard let id = client.bundleID, bundleIDs.contains(id) else { return nil }
    let cli = client.app.appendingPathComponent(
      "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
    )
    .resolvingSymlinksInPath()
    guard cli.path.hasPrefix(client.app.path + "/Contents/"),
      FileManager.default.isExecutableFile(atPath: cli.path)
    else { return nil }
    return CodexAdapter(app: client.app, cli: cli)
  }

  /// 只有宿主应用和内置命令都通过官方签名验证后，才允许执行诊断。
  func verified() -> Bool {
    let req = #"anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
    return [app, cli].allSatisfy {
      run("/usr/bin/codesign", ["--verify", "-R=" + req, $0.path], timeout: 45).status == 0
    }
  }

  static func passed(_ output: ResultText) -> Bool {
    output.status == 0 && output.text.contains("[ok] websocket")
      && output.text.contains("[ok] reachability")
  }

  func diagnose(proxy: Proxy) -> LaunchResult {
    guard verified() else { return .warning("无法验证客户端或内置 Codex 的签名。") }
    let check = run(
      "/usr/bin/curl",
      [
        "-q", "--proxy", proxy.url, "--noproxy", "", "--silent", "--head", "--output", "/dev/null",
        "--write-out", "%{http_connect}", "--max-time", "10", "https://chatgpt.com/",
      ], timeout: 13)
    guard check.status == 0, check.text == "200" else {
      return .warning("无法通过本机代理连接 chatgpt.com。请检查代理模式、端口和网络。")
    }
    let output = run(
      cli.path, ["doctor", "--network-only", "--no-color", "--ascii", "--summary"],
      env: environment(for: proxy), timeout: 38)
    guard Self.passed(output) else {
      return .warning("Codex 网络检测未通过。请检查内置诊断命令、登录状态和 WebSocket 网络策略。")
    }
    return .success("Codex 的 HTTPS 和 WebSocket 检测通过。此项不验证桌面端的远程会话连接。")
  }

  static func checkNode(_ fields: [Substring]) -> SessionState? {
    guard fields.contains(where: { $0 == nodeProxyKey + "=1" }) else {
      return .issue("代理地址匹配，但桌面端未启用 Node.js 代理。请保存工作后点击「重新启动」。")
    }
    return nil
  }

  /// 主程序和后台都收到代理后，才将差异归类为例外变更。
  static func sessionState(main: SessionState, backends: [SessionState]) -> SessionState {
    let states = [main] + backends
    for issue in [SessionState.proxyMismatch, .proxyMissing, .modeMismatch]
    where states.contains(issue) {
      return issue
    }
    for case .issue(let message) in states { return .issue(message) }
    if states.contains(.unreadable) { return .unreadable }
    if backends.isEmpty { return .pending("主程序已收到代理设置。打开 Codex 会话后，切回此窗口可自动复查。") }
    return states.contains(.bypassChanged) ? .bypassChanged : .matched
  }

  func session(root: pid_t, process: ProcessService) -> SessionState {
    let mainState = process.inspect(root, extraCheck: Self.checkNode)
    guard mainState == .matched || mainState == .bypassChanged else { return mainState }
    // 只核对当前客户端的顶层 app-server 和启动它的 Node.js 宿主进程。
    let listing = run("/bin/ps", ["-axww", "-o", "pid=,ppid=,comm="]).text
    var parents = [pid_t: pid_t]()
    var servers = Set<pid_t>()
    var workers = [pid_t]()
    var helpers = Set<pid_t>()
    for row in listing.split(separator: "\n") {
      let fields = row.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
      guard fields.count == 3, let pid = pid_t(fields[0]), let parent = pid_t(fields[1]) else {
        continue
      }
      parents[pid] = parent
      let command = fields[2].drop(while: { $0 == " " })
      if parent == root
        && command.hasPrefix(app.path + "/Contents/Frameworks/")
      {
        helpers.insert(pid)
      }
      if process.proxy.cuaProxy
        && command == app.path + "/Contents/Resources/cua_node/bin/node_repl"
      {
        workers.append(pid)
      }
      if command == cli.path {
        let args = run("/bin/ps", ["-ww", "-p", String(pid), "-o", "args="]).text
        if args.split(whereSeparator: { $0.isWhitespace }).contains("app-server") {
          servers.insert(pid)
        }
      }
    }
    var matches = Self.topLevelServers(
      root: root, servers: servers, parents: parents)
    let hosts = helpers.intersection(matches.compactMap { parents[$0] })
    matches.formUnion(hosts)
    let result = Self.sessionState(
      main: mainState,
      backends: matches.map { pid in
        process.inspect(pid, backend: true) { fields in
          fields.contains("--utility-sub-type=node.mojom.NodeService")
            ? Self.checkNode(fields) : nil
        }
      })
    guard process.proxy.cuaProxy, result == .matched || result == .bypassChanged else {
      return result
    }
    let snapshots = workers.filter { parents[$0].map(matches.contains) == true }.map {
      run("/bin/ps", ["eww", "-p", String($0), "-o", "command="]).text
    }
    return Self.cuaState(snapshots, process: process, base: result)
  }

  static func cuaState(_ snapshots: [String], process: ProcessService, base: SessionState)
    -> SessionState
  {
    var cuaFound = false
    var result = base
    for snapshot in snapshots {
      // cua_repl 和普通 node_repl 共用可执行文件，只检查带 CUA 标记的进程。
      let fields = snapshot.split(whereSeparator: { $0.isWhitespace })
      guard fields.contains(where: { $0.hasPrefix("CUA_REPL_ENABLED_SURFACES=") }) else { continue }
      cuaFound = true
      let state = process.classify(snapshot, backend: true, extraCheck: checkNode)
      if state == .bypassChanged {
        result = state
        continue
      }
      if state != .matched { return .cuaMissing }
    }
    return cuaFound ? result : .cuaPending
  }

  // 排除工具自行启动的嵌套会话，避免它们的环境变量影响主会话判断。
  static func topLevelServers(root: pid_t, servers: Set<pid_t>, parents: [pid_t: pid_t]) -> Set<
    pid_t
  > {
    servers.filter { pid in
      var id = pid
      for _ in 0..<32 {
        guard let parent = parents[id], parent > 1 else { break }
        if parent == root { return true }
        if servers.contains(parent) { return false }
        id = parent
      }
      return false
    }
  }
}
