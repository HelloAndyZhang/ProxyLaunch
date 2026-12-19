import AppKit
import XCTest

@testable import ProxyLaunchCore

final class CodexAdapterTests: XCTestCase {
  func testNodeProxyOptIn() {
    let proxy = Proxy(port: 7890, bypass: "localhost,example.test")
    let process = ProcessService(proxy: proxy)
    let vars = proxy.env.map { $0.key + "=" + $0.value }.joined(separator: " ")
    XCTAssertNil(proxy.env["NODE_USE_ENV_PROXY"])
    guard case .issue(let message) = process.classify(vars, extraCheck: CodexAdapter.checkNode)
    else {
      return XCTFail("缺少 Node 代理开关时应单独提示")
    }
    XCTAssertEqual(
      process.classify(vars + " NODE_USE_ENV_PROXY=0", extraCheck: CodexAdapter.checkNode),
      .issue(message))
    XCTAssertEqual(
      process.classify(vars + " NODE_USE_ENV_PROXY=1", extraCheck: CodexAdapter.checkNode),
      .matched)
    XCTAssertEqual(process.classify(vars, backend: true), .matched)
    XCTAssertEqual(
      CodexAdapter.sessionState(main: .bypassChanged, backends: [.matched, .issue(message)]),
      .issue(message))
  }

  func testSessionPrecedence() {
    XCTAssertEqual(
      CodexAdapter.sessionState(main: .matched, backends: [.bypassChanged]), .bypassChanged)
    XCTAssertEqual(
      CodexAdapter.sessionState(main: .bypassChanged, backends: [.matched]), .bypassChanged)
    XCTAssertEqual(
      CodexAdapter.sessionState(main: .bypassChanged, backends: [.proxyMissing]), .proxyMissing)
    XCTAssertEqual(
      CodexAdapter.sessionState(main: .bypassChanged, backends: [.unreadable]), .unreadable)
    guard case .pending = CodexAdapter.sessionState(main: .matched, backends: []) else {
      return XCTFail("后台尚未就绪")
    }
  }

  func testNetworkDiagnosticResults() {
    XCTAssertTrue(
      CodexAdapter.passed(.init(status: 0, text: "[ok] websocket\n[ok] reachability")))
    XCTAssertFalse(
      CodexAdapter.passed(.init(status: 0, text: "[!!] websocket\n[ok] reachability")))
    XCTAssertFalse(
      CodexAdapter.passed(.init(status: 1, text: "[ok] websocket\n[ok] reachability")))
    XCTAssertFalse(
      CodexAdapter.passed(.init(status: 1, text: "unrecognized subcommand 'doctor'")))
  }
  func testTopLevelServers() {
    let tree: [pid_t: pid_t] = [8: 7, 7: 6, 6: 5, 5: 4, 9: 4, 11: 10]
    XCTAssert(
      CodexAdapter.topLevelServers(root: 4, servers: [6, 8, 9, 11], parents: tree) == [6, 9])
  }

  func testAdapterSelection() throws {
    // 仅模拟目录结构，不执行假客户端，也不依赖本机安装的应用。
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    for id in ["com.openai.codex", "local.proxylaunch.tests.other"] {
      let app = root.appendingPathComponent(id + ".app")
      let dir = app.appendingPathComponent("Contents")
      let cli = dir.appendingPathComponent("Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
      try fm.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
      try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"], format: .xml,
        options: 0
      ).write(to: dir.appendingPathComponent("Info.plist"))
      let client = Client(app: app.resolvingSymlinksInPath())
      XCTAssertNil(AdapterLayer.match(client))
      try Data().write(to: cli)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
      for mode in [LaunchMode.automatic, .environment, .chromium] {
        let service = LaunchService(
          client: client,
          proxy: Proxy(port: 7897, bypass: "localhost", chromium: mode.usesChromium(for: client)))
        XCTAssertEqual(
          service.environment["NODE_USE_ENV_PROXY"], id == "com.openai.codex" ? "1" : nil)
        XCTAssertEqual(service.environment["NO_PROXY"], "localhost")
      }
    }
  }
}
