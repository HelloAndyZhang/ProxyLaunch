import XCTest

@testable import ProxyLaunchCore

final class CuaProxyTests: XCTestCase {
  let app = URL(fileURLWithPath: "/Test App.app")
  let cli = URL(
    fileURLWithPath: "/Test App.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
  let manifest = Data(
    #"""
    {"mcpServers":{"cua_repl":{
      "command":"/Test App.app/Contents/Resources/cua_node/bin/node_repl",
      "args":["--require-browser-access"],"enabled":true,
      "env_vars":["EXISTING","HTTP_PROXY"],"env":{"ORIGINAL":"hello \"world\""},
      "tools":{"js":{"output_token_limit":25000}}
    }}}
    """#.utf8)

  private func fixture() throws -> (home: URL, file: URL) {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? fm.removeItem(at: home) }
    let version = home.appendingPathComponent(
      "plugins/cache/openai-bundled/unified-computer-use/42")
    try fm.createDirectory(at: version, withIntermediateDirectories: true)
    let file = version.appendingPathComponent(".mcp.json")
    try manifest.write(to: file)
    return (home, file)
  }

  private func names(_ file: URL) throws -> [String] {
    let data = try Data(contentsOf: file)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    return try XCTUnwrap(json.value(forKeyPath: "mcpServers.cua_repl.env_vars") as? [String])
  }

  func testAppendMissingNamesOnlyOnce() throws {
    let (home, file) = try fixture()
    let adapter = CodexAdapter(app: app, cli: cli, home: home)
    XCTAssertTrue(adapter.configureCua())
    let expectedNames = ["EXISTING"] + CuaProxy.proxyKeys
    XCTAssertEqual(try names(file), expectedNames)
    let expected = String(decoding: manifest, as: UTF8.self).replacingOccurrences(
      of: #"["EXISTING","HTTP_PROXY"]"#,
      with: String(decoding: try JSONEncoder().encode(expectedNames), as: UTF8.self))
    let actual = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary
    XCTAssertEqual(
      actual, try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary)

    let id =
      try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
    XCTAssertTrue(adapter.configureCua())
    XCTAssertEqual(
      try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber,
      id)
  }

  func testAppendToNewOfficialManifest() throws {
    let (home, file) = try fixture()
    try CuaProxy.apply(home: home, app: app)
    let next = String(decoding: manifest, as: UTF8.self).replacingOccurrences(
      of: "HTTP_PROXY", with: "HTTPS_PROXY")
    try Data(next.utf8).write(to: file, options: .atomic)
    try CuaProxy.apply(home: home, app: app)
    XCTAssertEqual(
      try names(file),
      ["EXISTING", "HTTPS_PROXY"] + CuaProxy.proxyKeys.filter { $0 != "HTTPS_PROXY" })
  }

  func testIgnoreOtherVersionsAndSymlinks() throws {
    let (home, file) = try fixture()
    let fm = FileManager.default
    let version = file.deletingLastPathComponent()
    let other = version.deletingLastPathComponent().appendingPathComponent("43")
    try fm.copyItem(at: version, to: other)
    XCTAssertThrowsError(try CuaProxy.apply(home: home, app: app))
    try fm.removeItem(at: other)
    let target = home.appendingPathComponent("external")
    try fm.moveItem(at: file, to: target)
    try fm.createSymbolicLink(at: file, withDestinationURL: target)
    XCTAssertThrowsError(try CuaProxy.apply(home: home, app: app))
    XCTAssertEqual(try Data(contentsOf: target), manifest)
  }

  func testStartupRequiresCurrentClientAndCompletedReconciliation() throws {
    let (home, _) = try fixture()
    let startup = CuaStartup(since: Date().addingTimeInterval(-2), logs: home)
    let directory = try XCTUnwrap(startup.directories.first)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let log = directory.appendingPathComponent("codex-desktop-session-321-t0-i1-123-0.log")
    let prefix = "info [bundled-plugins] bundled_plugins_reconcile_"
    let early = prefix + "completed reason=focus\n" + prefix + "started reason=startup\n"
    try Data(early.utf8).write(to: log)
    XCTAssertFalse(startup.ready(pid: 321))
    let completed =
      "2026-01-01T00:00:00.000Z " + prefix
      + "completed hasExternalPluginStateSync=true reason=startup\n"
    let ready = "info [BrowserUseThreadConfig] browser_use_runtime_paths_selected platform=darwin\n"
    try Data((early + completed + ready).utf8)
      .write(to: log)
    XCTAssertFalse(startup.ready(pid: 32))
    XCTAssertFalse(CuaStartup(since: Date().addingTimeInterval(10), logs: home).ready(pid: 321))
    XCTAssertTrue(startup.ready(pid: 321))
  }

  func testStartupWaitsForQueuedFocusSync() throws {
    let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let end = try format.parse("2026-12-28T09:34:04.725Z")
    let prefix = "info [bundled-plugins] bundled_plugins_reconcile_"
    let runtime =
      "info [BrowserUseThreadConfig] browser_use_runtime_paths_selected platform=darwin\n"
    var log = runtime + "2026-12-28T09:34:04.725Z " + prefix + "completed reason=startup\n"
    func ready(_ elapsed: TimeInterval) -> Bool {
      CuaStartup.ready(in: Data(log.utf8), now: end.addingTimeInterval(elapsed))
    }
    XCTAssertFalse(ready(1.3))
    XCTAssertTrue(ready(3.1), "没有打开会话时也要完成启动检查")
    XCTAssertTrue(CuaStartup.ready(in: Data((log + runtime).utf8), now: end))

    log += prefix + "started hasExternalPluginStateSync=true queued=true reason=focus\n"
    XCTAssertFalse(ready(1.4))
    log += runtime
    XCTAssertFalse(ready(1.53))
    XCTAssertFalse(ready(4), "同步仍在进行时不能提前写入")
    log += prefix + "completed hasExternalPluginStateSync=true reason=focus\n"
    XCTAssertTrue(ready(1.55))
  }

  func testSwitchKeepsClientEnvironment() {
    let adapter = CodexAdapter(app: app, cli: cli)
    for enabled in [true, false] {
      let proxy = Proxy(port: 7897, bypass: "localhost", cuaProxy: enabled)
      var expected = proxy.env
      expected["NODE_USE_ENV_PROXY"] = "1"
      XCTAssertEqual(adapter.environment(for: proxy), expected)
    }
  }

  func testRejectsUnexpectedPlugin() throws {
    let (home, file) = try fixture()
    let input = String(decoding: manifest, as: UTF8.self)
    for invalid in [
      input.replacingOccurrences(of: "--require-browser-access", with: "--other"),
      input.replacingOccurrences(of: "node_repl", with: "other"),
      input.replacingOccurrences(of: "ORIGINAL", with: "HTTPS_PROXY"),
      input.replacingOccurrences(of: "true", with: "false"),
    ] {
      try Data(invalid.utf8).write(to: file)
      XCTAssertThrowsError(try CuaProxy.apply(home: home, app: app))
      XCTAssertEqual(try Data(contentsOf: file), Data(invalid.utf8))
    }
  }

  func testWorkerStates() {
    let proxy = Proxy(port: 7897, bypass: "localhost", cuaProxy: true)
    let process = ProcessService(proxy: proxy)
    let worker = "CUA_REPL_ENABLED_SURFACES=chrome PATH=/bin"
    let good =
      worker + " NODE_USE_ENV_PROXY=1 "
      + proxy.env.map { $0.key + "=" + $0.value }.joined(separator: " ")
    func state(_ rows: [String]) -> SessionState {
      CodexAdapter.cuaState(rows, process: process, base: .matched)
    }
    XCTAssertEqual(state(["node_repl PATH=/bin"]), .cuaPending)
    XCTAssertEqual(state([worker]), .cuaMissing)
    XCTAssertEqual(state([good, worker]), .cuaMissing)
    let ordinary = "NODE_REPL_INSTRUCTIONS_USE_CASE_BROWSER=1 PATH=/bin"
    XCTAssertEqual(state([ordinary]), .cuaPending)
    XCTAssertEqual(state([good]), .matched)
    XCTAssertEqual(state([ordinary, good]), .matched)
    XCTAssertEqual(state([good.replacingOccurrences(of: "7897", with: "8111")]), .cuaMissing)
  }
}
