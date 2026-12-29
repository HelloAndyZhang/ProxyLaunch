import XCTest

@testable import ProxyLaunchCore

final class NodeReplHooksTests: XCTestCase {
  private typealias Object = [String: Any]
  private let home = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString)
  private var file: URL { home.appendingPathComponent("hooks.json") }
  private var hooks: NodeReplHooks { NodeReplHooks(home: home) }

  override func tearDownWithError() throws {
    if FileManager.default.fileExists(atPath: home.path) {
      try FileManager.default.removeItem(at: home)
    }
  }

  private func config() throws -> Object {
    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? Object)
  }

  func testInstallIsIdempotentAndOnlyMatchesOrdinaryJS() throws {
    XCTAssertEqual(try hooks.state(), .absent)
    try hooks.setEnabled(false)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    try hooks.setEnabled(true)
    XCTAssertEqual(try hooks.state(), .installed)
    let original = try Data(contentsOf: file)
    try hooks.setEnabled(true)
    XCTAssertEqual(try Data(contentsOf: file), original)
    let events = try XCTUnwrap(config()["hooks"] as? [String: [Object]])
    XCTAssertEqual(Set(events.keys), ["PreToolUse", "PostToolUse", "Stop"])
    for (name, groups) in events {
      XCTAssertEqual(groups.count, 1)
      let group = try XCTUnwrap(groups.first)
      XCTAssertEqual(group["matcher"] as? String, name == "Stop" ? nil : "^mcp__node_repl__js$")
      let actions = try XCTUnwrap(group["hooks"] as? [Object])
      XCTAssertEqual(actions.count, 1)
      XCTAssertEqual(actions.first?["type"] as? String, "mcp_tool")
      XCTAssertEqual(actions.first?["server"] as? String, "node_repl")
      XCTAssertEqual(actions.first?["tool"] as? String, "js")
    }
    try hooks.setEnabled(false)
    XCTAssertEqual(try hooks.state(), .absent)
    XCTAssertTrue(try XCTUnwrap(config()["hooks"] as? Object).isEmpty)
  }

  func testPreservesUnrelatedHooksIncludingSameMatcherAndRepairsMissingEvent() throws {
    let user = #"""
      {"hooks":{
        "PreToolUse":[{"matcher":"^mcp__node_repl__js$","hooks":[
          {"type":"mcp_tool","server":"node_repl","tool":"js","input":{"code":"nodeRepl.write('{}')"}}
        ]}],
        "Stop":[{"hooks":[{"type":"command","command":"echo done"}]}],
        "SessionStart":[{"hooks":[{"type":"command","command":"echo ready"}]}]
      },"other":{"keep":true}}
      """#
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try Data(user.utf8).write(to: file)
    let before = try config() as NSDictionary
    try hooks.setEnabled(true)
    var doc = try config()
    var events = try XCTUnwrap(doc["hooks"] as? [String: [Object]])
    XCTAssertEqual(events["PreToolUse"]?.count, 2)
    XCTAssertEqual(events["Stop"]?.count, 2)
    events["PostToolUse"] = nil
    doc["hooks"] = events
    try JSONSerialization.data(withJSONObject: doc).write(to: file)
    XCTAssertEqual(try hooks.state(), .incomplete)
    try hooks.setEnabled(true)
    XCTAssertEqual(try hooks.state(), .installed)
    try hooks.setEnabled(false)
    XCTAssertEqual(try config() as NSDictionary, before)
  }

  func testEveryPartialInstallationCanBeRepairedOrRemoved() throws {
    try hooks.setEnabled(true)
    let complete = try config()
    let events = try XCTUnwrap(complete["hooks"] as? Object)
    for name in events.keys {
      for partial in [events.filter { $0.key == name }, events.filter { $0.key != name }] {
        let original = try JSONSerialization.data(withJSONObject: ["hooks": partial])
        try original.write(to: file)
        XCTAssertEqual(try hooks.state(), .incomplete)
        XCTAssertEqual(try Data(contentsOf: file), original)
        try hooks.setEnabled(true)
        XCTAssertEqual(try config() as NSDictionary, complete as NSDictionary)
        try original.write(to: file)
        try hooks.setEnabled(false)
        XCTAssertEqual(try hooks.state(), .absent)
        XCTAssertTrue(try XCTUnwrap(config()["hooks"] as? Object).isEmpty)
      }
    }
  }

  func testModifiedDefinitionAndDuplicatesAreRepairedWithoutLeftovers() throws {
    try hooks.setEnabled(true)
    let complete = try config()
    let events = try XCTUnwrap(complete["hooks"] as? [String: [Object]])
    let group = try XCTUnwrap(events["PreToolUse"]?.first)
    let action = try XCTUnwrap((group["hooks"] as? [Object])?.first)
    let code = try XCTUnwrap((action["input"] as? [String: String])?["code"])
    var timeout = action
    timeout["timeout"] = 8
    var script = action
    script["input"] = ["code": code + "\n// edited"]
    var message = action
    message["statusMessage"] = "已修改"
    var matcher = group
    matcher["matcher"] = ".*"
    let changed = [timeout, script, message].map {
      group.merging(["hooks": [$0]]) { _, new in new }
    }
    for groups in changed.map({ [$0] }) + [[matcher], [group, group], [changed[0], group]] {
      var modified = events
      modified["PreToolUse"] = groups
      let data = try JSONSerialization.data(withJSONObject: ["hooks": modified])
      try data.write(to: file)
      XCTAssertEqual(try hooks.state(), .incomplete)
      try hooks.setEnabled(true)
      XCTAssertEqual(try hooks.state(), .installed)
      XCTAssertEqual(try config() as NSDictionary, complete as NSDictionary)
      try data.write(to: file)
      try hooks.setEnabled(false)
      XCTAssertTrue(try XCTUnwrap(config()["hooks"] as? Object).isEmpty)
    }
  }

  func testRepairAndRemovalPreserveOtherActionsInSameGroup() throws {
    try hooks.setEnabled(true)
    var events = try XCTUnwrap(config()["hooks"] as? [String: [Object]])
    var group = try XCTUnwrap(events["PreToolUse"]?.first)
    let action = try XCTUnwrap((group["hooks"] as? [Object])?.first)
    var custom = action
    custom["input"] = ["code": "nodeRepl.write('{}')"]
    var other = action
    other["server"] = "other"
    group["hooks"] = [custom, action, action, other]
    events["PreToolUse"] = [group]
    try JSONSerialization.data(withJSONObject: ["hooks": events]).write(to: file)
    XCTAssertEqual(try hooks.state(), .incomplete)
    try hooks.setEnabled(true)
    group["hooks"] = [custom, action, other]
    events["PreToolUse"] = [group]
    XCTAssertEqual(try config() as NSDictionary, ["hooks": events] as NSDictionary)
    XCTAssertEqual(try hooks.state(), .installed)
    try hooks.setEnabled(false)
    group["hooks"] = [custom, other]
    XCTAssertEqual(try config() as NSDictionary, ["hooks": ["PreToolUse": [group]]] as NSDictionary)
    XCTAssertEqual(try hooks.state(), .absent)
  }

  func testRejectsUnreadableConfigAndSymlink() throws {
    let fm = FileManager.default
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    for bad in [
      "{", "[]", #"{"hooks":[]}"#, #"{"hooks":{"Stop":"invalid"}}"#,
      #"{"hooks":{"PreToolUse":[{"hooks":{}}]}}"#,
    ] {
      let data = Data(bad.utf8)
      try data.write(to: file)
      XCTAssertThrowsError(try hooks.state())
      XCTAssertThrowsError(try hooks.setEnabled(true))
      XCTAssertThrowsError(try hooks.setEnabled(false))
      XCTAssertEqual(try Data(contentsOf: file), data)
    }
    try fm.removeItem(at: file)
    let target = home.appendingPathComponent("other.json")
    try Data("{}".utf8).write(to: target)
    try fm.createSymbolicLink(at: file, withDestinationURL: target)
    XCTAssertThrowsError(try hooks.setEnabled(true))
    XCTAssertEqual(try Data(contentsOf: target), Data("{}".utf8))
  }

  // 在独立 Node 进程里替换系统代理读取，不联网、不修改本机网络或 Codex 配置。
  func testProxyLifecycleInBundledNode() throws {
    let node = try bundledNode()
    try hooks.setEnabled(true)
    let script = #"""
      import assert from 'node:assert/strict'
      import child from 'node:child_process'
      import { syncBuiltinESMExports } from 'node:module'
      import http from 'node:http'
      import { readFileSync } from 'node:fs'
      const { hooks } = JSON.parse(readFileSync(process.argv[1], 'utf8'))
      const settings = {
        HTTPEnable: 1, HTTPProxy: 'localhost', HTTPPort: 31010,
        HTTPSEnable: 1, HTTPSProxy: '127.0.0.1', HTTPSPort: 31011,
        ExceptionsList: ['*.example.test', '<local>', 'localhost']
      }
      child.execFileSync = () => JSON.stringify(settings)
      syncBuiltinESMExports()
      async function invoke(name) {
        const code = hooks[name][0].hooks[0].input.code
        const AsyncFunction = (async () => {}).constructor
        let output
        await new AsyncFunction('nodeRepl', code)({write: s => {output = JSON.parse(s)}})
        return output
      }
      const current = () => http.globalAgent.options.proxyEnv
      const original = current()
      await invoke('Stop')
      assert.deepEqual(await invoke('PreToolUse'), {})
      assert.equal(current().HTTPS_PROXY, 'http://127.0.0.1:31011')
      assert.equal(current().NO_PROXY, 'localhost,127.0.0.1,::1,[::1],.example.test')
      await invoke('PostToolUse')
      assert.deepEqual(current(), original)
      settings.HTTPSProxy = 'remote.example'
      await invoke('PreToolUse')
      assert.equal(current().HTTP_PROXY, 'http://127.0.0.1:31010')
      settings.HTTPPort = 31012
      await invoke('PreToolUse')
      assert.equal(current().HTTP_PROXY, 'http://127.0.0.1:31012')
      await invoke('Stop')
      assert.deepEqual(current(), original)
      settings.HTTPEnable = 0
      assert.ok((await invoke('PreToolUse')).systemMessage)
      assert.deepEqual(current(), original)
      """#
    let result = ProxyLaunchCore.run(
      node, ["--input-type=module", "-e", script, file.path], removing: CuaProxy.proxyKeys)
    XCTAssertEqual(result.status, 0, result.text)
  }

  private func bundledNode() throws -> String {
    let paths = ["ChatGPT", "Codex"].map {
      "/Applications/\($0).app/Contents/Resources/cua_node/bin/node"
    }
    guard let node = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
      throw XCTSkip("未安装带 Node 的桌面客户端")
    }
    return node
  }
}
