import AppKit
import XCTest

@testable import ProxyLaunchCore

final class LaunchTests: XCTestCase {
  func testProxyFeedback() {
    let client = Client(app: Bundle.main.bundleURL, bundleID: nil)
    let service = LaunchService(client: client, proxy: Proxy(port: 7890, bypass: ""))
    XCTAssertEqual(service.status(for: .matched), ProxyStatus(title: "代理配置正常", tone: .success))
    XCTAssertEqual(
      service.status(for: .unreadable), ProxyStatus(title: "暂时无法获取代理配置", tone: .info))
    XCTAssertEqual(
      service.status(for: .proxyMissing), ProxyStatus(title: "未使用当前代理配置", tone: .caution))
    XCTAssertEqual(
      service.status(for: .proxyMismatch), ProxyStatus(title: "代理配置已变更", tone: .caution))
    XCTAssertEqual(
      service.status(for: .modeMismatch),
      ProxyStatus(title: "启动方式已变更", tone: .info, detail: "重新启动应用后生效。"))
    for state in [SessionState.matched, .unreadable, .bypassChanged, .pending("等待会话")] {
      XCTAssertEqual(service.launchResult(state), .status(service.status(for: state)))
    }
    for state in [SessionState.proxyMissing, .proxyMismatch, .modeMismatch] {
      guard case .warning(let message) = service.launchResult(state) else {
        return XCTFail("应保留警告：\(state)")
      }
      XCTAssertFalse(message.contains("重新启动"), "刚启动后不应提示反复重启")
    }
  }

  private func makeFixture() throws -> Client {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
      UUID().uuidString)
    addTeardownBlock { try? fm.removeItem(at: root) }
    let app = root.appendingPathComponent("Mock Client.app")
    let contents = app.appendingPathComponent("Contents")
    let bin = contents.appendingPathComponent("MacOS")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    let plist: [String: Any] = [
      "CFBundleIdentifier": "local.proxylaunch.tests.\(UUID().uuidString)",
      "CFBundleExecutable": "fixture", "CFBundlePackageType": "APPL", "LSUIElement": true,
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(
      to: contents.appendingPathComponent("Info.plist"))
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/MockClient.swift")
    let binary = bin.appendingPathComponent("fixture")
    let compiler = ProxyLaunchCore.run(
      "/usr/bin/xcrun", ["swiftc", source.path, "-o", binary.path], timeout: 60)
    XCTAssertEqual(compiler.status, 0, compiler.text)
    let worker = bin.appendingPathComponent("fixture-worker")
    try fm.copyItem(at: binary, to: worker)
    let client = try XCTUnwrap(AppDiscoveryService.find(app))
    XCTAssertEqual(client.bundleID, plist["CFBundleIdentifier"] as? String)
    return client
  }

  func testRestartOnlyAfterGracefulExit() async throws {
    let client = try makeFixture()
    let service = LaunchService(client: client, proxy: Proxy(port: 7890, bypass: "localhost"))
    let opened = ProxyLaunchCore.run(
      "/usr/bin/open", ["-a", client.app.path, "--args", "--cancel-first-quit"])
    XCTAssertEqual(opened.status, 0)
    for _ in 0..<40 {
      if ProcessService.running(client)?.isFinishedLaunching == true { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    let original = try XCTUnwrap(ProcessService.running(client))
    let invalid = LaunchService(
      client: client, proxy: service.proxy,
      adapter: CodexAdapter(
        app: client.app, cli: client.app.appendingPathComponent("Contents/MacOS/fixture-worker")))
    guard case .warning = invalid.start(restarting: original) else { return XCTFail("预检应失败") }
    XCTAssertEqual(ProcessService.instances(client), [original], "预检失败不能退出应用")
    // 已运行时“启动”不能升级为重启。第一次明确重启时模拟应用取消退出。
    guard case .info = service.openAndCheck(restarting: nil) else {
      return XCTFail("不应重复启动")
    }
    guard case .warning = service.openAndCheck(restarting: original, timeout: 1)
    else {
      return XCTFail("取消退出后不应启动新实例")
    }
    XCTAssertFalse(original.isTerminated)
    XCTAssertEqual(ProcessService.instances(client), [original])
    let result = service.openAndCheck(restarting: original, timeout: 5)
    XCTAssertEqual(result, .status(service.status(for: .matched)))
    let current = try XCTUnwrap(ProcessService.running(client))
    XCTAssertTrue(original.isTerminated)
    XCTAssertNotEqual(current.processIdentifier, original.processIdentifier)
    XCTAssertEqual(service.state(), .matched)
    // 旧实例的重启请求不能终止新实例。
    guard case .warning = service.openAndCheck(restarting: original) else {
      return XCTFail("应阻止重启过期实例")
    }
    XCTAssertFalse(current.isTerminated)
    for _ in 0..<50 {
      if current.isTerminated { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTAssertTrue(current.isTerminated)
  }

  func testDisabledCuaLeavesManifestToClient() throws {
    let client = try makeFixture()
    let home = client.app.deletingLastPathComponent()
    let version = home.appendingPathComponent(
      "plugins/cache/openai-bundled/unified-computer-use/42")
    try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
    let file = version.appendingPathComponent(".mcp.json")
    let original = Data(#"{"mcpServers":{"cua_repl":{"env_vars":["HTTP_PROXY"]}}}"#.utf8)
    try original.write(to: file)
    let adapter = CodexAdapter(
      app: client.app, cli: client.app.appendingPathComponent("Contents/MacOS/fixture-worker"),
      home: home)
    let service = LaunchService(
      client: client, proxy: Proxy(port: 7890, cuaProxy: false), adapter: adapter)

    // 模拟客户端不执行插件同步。关闭时无需等待同步，也不应自行移除变量。
    let result = service.openAndCheck(restarting: nil, timeout: 1)
    XCTAssertEqual(result, .status(service.status(for: .matched)))
    XCTAssertEqual(try Data(contentsOf: file), original)
  }

  func testLaunchAndBackendInheritance() throws {
    let generic = try makeFixture()
    let app = generic.app
    let worker = app.appendingPathComponent("Contents/MacOS/fixture-worker")
    XCTAssertNil(AdapterLayer.match(generic))
    let adapter = CodexAdapter(app: app, cli: worker)
    XCTAssertFalse(adapter.verified())
    let sample = Proxy(port: 7890, bypass: "localhost,127.0.0.1")
    XCTAssert(sample.appArguments.isEmpty)
    guard case .warning = adapter.diagnose(proxy: sample) else { return XCTFail("未签名客户端不能执行诊断") }

    let chrome = Proxy(port: 7890, bypass: "localhost,test.local", chromium: true)
    // 先运行普通应用，再复用同一个模拟客户端验证适配后的两种启动方式。
    for service in [
      LaunchService(client: generic, proxy: sample),
      LaunchService(client: generic, proxy: sample, adapter: adapter),
      LaunchService(client: generic, proxy: chrome, adapter: adapter),
    ] {
      let settings = service.proxy
      XCTAssert(service.launch())
      var actual = SessionState.absent
      for _ in 0..<24 {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        actual = service.state()
        if actual == .matched { break }
      }
      XCTAssert(actual == .matched, "Unexpected fixture status \(actual)")
      XCTAssertEqual(service.inspect(), ProxyStatus(title: "代理配置正常", tone: .success))
      let pid = try XCTUnwrap(ProcessService.running(generic)?.processIdentifier)
      let snapshot = ProcessService(proxy: settings)
      let expectedFlag = service.adapter != nil
      XCTAssertEqual(
        snapshot.inspect(pid) { fields in
          fields.contains("NODE_USE_ENV_PROXY=1") == expectedFlag ? nil : .issue("代理开关与应用类型不符")
        }, .matched)
      XCTAssert(LaunchService(client: generic, proxy: settings).state() == .matched)
      XCTAssert(LaunchService(client: generic, proxy: Proxy(port: 7897)).state() == .proxyMismatch)
      let updated = Proxy(port: 7890, bypass: "other.test", chromium: settings.chromium)
      XCTAssert(LaunchService(client: generic, proxy: updated).state() == .bypassChanged)
      XCTAssert(
        LaunchService(client: generic, proxy: updated, adapter: service.adapter).state()
          == .bypassChanged)
      // 等待模拟程序退出，确保下一轮验证的是全新进程。
      for _ in 0..<45 {
        if ProcessService.running(generic) == nil { break }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
      }
      XCTAssert(ProcessService.running(generic) == nil, "Fixture did not terminate")
    }
  }
}
