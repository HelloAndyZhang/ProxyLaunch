import Foundation

/// hooks.json 属于整个 CODEX_HOME。用文件中的配置作为开关状态，不在各个应用里另存一份。
package struct NodeReplHooks {
  package enum State { case absent, installed, incomplete }

  private typealias Object = [String: Any]
  private let file: URL

  package init() {
    self.init(home: CodexAdapter.defaultHome)
  }

  init(home: URL) {
    file = home.resolvingSymlinksInPath().appendingPathComponent("hooks.json")
  }

  // 只有钩子自己的局部变量在函数内。用户代码仍由同一个 REPL 以顶层代码执行。
  // 直接把代码交给 Codex 审查，避免引入独立脚本及其路径、更新和清理问题。
  private static let enable = #"""
    nodeRepl.write(JSON.stringify(await (async () => {
      const key = Symbol.for('proxylaunch.node_repl.restore')
      globalThis[key]?.()
      const { execFileSync } = await import('node:child_process')
      const { setGlobalProxyFromEnv } = await import('node:http')
      const script = `
        ObjC.import('SystemConfiguration')
        JSON.stringify(ObjC.deepUnwrap(ObjC.castRefToObject($.SCDynamicStoreCopyProxies(null))))
      `
      const settings = JSON.parse(execFileSync('/usr/bin/osascript',
        ['-l', 'JavaScript', '-e', script], { encoding: 'utf8', timeout: 2500 }))
      const bypass = new Set(['localhost', '127.0.0.1', '::1', '[::1]'])
      for (const rule of settings.ExceptionsList ?? []) {
        if (rule && rule !== '<local>') bypass.add(rule.replace(/^\*\./, '.'))
      }
      for (const scheme of ['HTTPS', 'HTTP']) {
        if (!settings[scheme + 'Enable']) continue
        const host = settings[scheme + 'Proxy']?.toLowerCase()
        const port = settings[scheme + 'Port']
        if (!['localhost', '127.0.0.1'].includes(host)) continue
        if (!Number.isInteger(port) || port < 1 || port > 65535) continue
        const url = 'http://127.0.0.1:' + port
        const restore = setGlobalProxyFromEnv({
          HTTP_PROXY: url, HTTPS_PROXY: url, NO_PROXY: [...bypass].join(',')
        })
        globalThis[key] = () => {
          delete globalThis[key]
          restore()
        }
        return {}
      }
      return { systemMessage: '未找到本机系统 HTTP 代理，node_repl 沿用原网络设置，可能直连。' }
    })()))
    """#

  // 工具抛错时可能跳过 PostToolUse。Stop 和下次 PreToolUse 只恢复尚未清理的设置。
  private static let restore = """
    globalThis[Symbol.for('proxylaunch.node_repl.restore')]?.()
    nodeRepl.write('{}')
    """

  private static let events = ["PreToolUse", "PostToolUse", "Stop"]
  private static func handler(_ event: String) -> Object {
    let before = event == "PreToolUse"
    return [
      "type": "mcp_tool", "server": "node_repl", "tool": "js", "timeout": 5,
      "statusMessage": before ? "ProxyLaunch · 设置 node_repl 代理" : "ProxyLaunch · 恢复 node_repl 网络设置",
      "input": ["code": before ? enable : restore],
    ]
  }

  // 只识别普通 REPL 的代理动作。脚本有改动时，需同时匹配专用的恢复键和提示。
  private static func isProxyAction(_ action: Object, expected: Object) -> Bool {
    guard action["type"] as? String == "mcp_tool", action["server"] as? String == "node_repl",
      action["tool"] as? String == "js", let code = (action["input"] as? Object)?["code"] as? String
    else { return false }
    return code == enable || code == restore
      || (code.contains("proxylaunch.node_repl.restore")
        && action["statusMessage"] as? String == expected["statusMessage"] as? String)
  }

  private func read() throws -> Data? {
    do {
      let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard info.isRegularFile == true, info.isSymbolicLink != true else {
        throw CocoaError(.fileReadUnsupportedScheme)
      }
      return try Data(contentsOf: file)
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    }
  }

  private func parse(_ data: Data?) throws -> Object {
    guard let data else { return [:] }
    guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
      root["hooks"] == nil || root["hooks"] is Object
    else { throw CocoaError(.fileReadCorruptFile) }
    return root
  }

  // 状态判断和写入共用同一套规则。无需改动时返回 nil，读取状态不会写文件。
  private static func changes(to root: Object, enabled: Bool) throws -> Object? {
    var hooks = root["hooks"] as? Object ?? [:]
    var changed = false
    for event in events {
      guard let groups = (hooks[event] ?? []) as? [Object] else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let matcher = event == "Stop" ? nil : "^mcp__node_repl__js$"
      let expected = handler(event)
      var placed = false
      var result = [Object]()
      for var group in groups {
        guard let actions = group["hooks"] as? [Object] else {
          throw CocoaError(.fileReadCorruptFile)
        }
        // 在原位置修复首个匹配的动作。删除重复项时保留同组的用户动作和顺序。
        let kept = actions.compactMap { action -> Object? in
          guard isProxyAction(action, expected: expected) else { return action }
          guard enabled, !placed, group["matcher"] as? String == matcher else { return nil }
          placed = true
          return expected
        }
        if kept.isEmpty && !actions.isEmpty { continue }
        group["hooks"] = kept
        result.append(group)
      }
      if enabled && !placed {
        var group: Object = ["hooks": [expected]]
        group["matcher"] = matcher
        result.append(group)
      }
      guard !(groups as NSArray).isEqual(to: result) else { continue }
      hooks[event] = result.isEmpty ? nil : result
      changed = true
    }
    return changed ? hooks : nil
  }

  package func state() throws -> State {
    let root = try parse(read())
    guard try Self.changes(to: root, enabled: false) != nil else { return .absent }
    return try Self.changes(to: root, enabled: true) == nil ? .installed : .incomplete
  }

  package func setEnabled(_ enabled: Bool) throws {
    let original = try read()
    var root = try parse(original)
    guard let hooks = try Self.changes(to: root, enabled: enabled) else { return }
    root["hooks"] = hooks
    let updated = try JSONSerialization.data(
      withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    guard try read() == original else { throw CocoaError(.fileWriteUnknown) }
    if original == nil {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try updated.write(to: file, options: .withoutOverwriting)
    } else {
      try updated.write(to: file, options: .atomic)
    }
  }
}
