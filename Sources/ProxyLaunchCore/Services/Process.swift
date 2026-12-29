import AppKit

enum SessionState: Equatable {
  case matched, bypassChanged, proxyMissing, proxyMismatch, modeMismatch, unreadable, absent, other
  case cuaPending, cuaMissing
  case pending(String)
  case issue(String)
}

/// 只处理进程和通用代理参数。子进程可以继承环境变量，但无需保留主程序的 Chromium 参数。
package struct ProcessService {
  let proxy: Proxy
  package static func running(_ client: Client) -> NSRunningApplication? {
    instances(client).first
  }

  static func instances(_ client: Client) -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
      $0.bundleURL?.resolvingSymlinksInPath().path == client.app.path && !$0.isTerminated
    }
  }

  static func competing(_ client: Client) -> Bool {
    guard let id = client.bundleID else { return false }
    return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
      $0.bundleURL?.resolvingSymlinksInPath().path != client.app.path && !$0.isTerminated
    }
  }

  func inspect(
    _ pid: pid_t, backend: Bool = false, extraCheck: ([Substring]) -> SessionState? = { _ in nil }
  ) -> SessionState {
    // 仅在内存中解析指定进程的快照，避免将命令行和环境变量写入日志。
    let result = run("/bin/ps", ["eww", "-p", String(pid), "-o", "command="])
    guard result.status == 0 else { return .unreadable }
    return classify(result.text, backend: backend, extraCheck: extraCheck)
  }

  func classify(
    _ snapshot: String, backend: Bool = false,
    extraCheck: ([Substring]) -> SessionState? = { _ in nil }
  ) -> SessionState {
    let fields = snapshot.split(whereSeparator: { $0.isWhitespace })
    func values(_ prefixes: String...) -> [String] {
      fields.compactMap { field in
        guard let prefix = prefixes.first(where: { field.hasPrefix($0) }) else { return nil }
        return String(field.dropFirst(prefix.count))
      }
    }
    let http = values("HTTP_PROXY=", "http_proxy=")
    let https = values("HTTPS_PROXY=", "https_proxy=")
    let servers = values("--proxy-server=")
    let bypassValues = values("NO_PROXY=", "no_proxy=")
    // 系统没有返回环境信息时，不能据此认定代理未生效。
    if http.isEmpty && https.isEmpty && bypassValues.isEmpty
      && values("PATH=", "HOME=", "USER=", "TMPDIR=", "SHELL=").isEmpty
    {
      return .unreadable
    }
    if (http + https + servers).contains(where: { !$0.isEmpty && $0 != proxy.url }) {
      return .proxyMismatch
    }
    guard http.contains(proxy.url), https.contains(proxy.url),
      !http.contains(""), !https.contains("")
    else { return .proxyMissing }
    if !backend && proxy.chromium != servers.contains(proxy.url) { return .modeMismatch }
    // 先检查必需的启动参数，不能让例外变更掩盖代理缺失。
    if let issue = extraCheck(fields) { return issue }
    let expected = Set(proxy.exceptions)
    if bypassValues.isEmpty && !expected.isEmpty { return .bypassChanged }
    for list in bypassValues {
      if Set(list.split(separator: ",").map(String.init)) != expected { return .bypassChanged }
    }
    if !backend {
      let browserRules = values("--proxy-bypass-list=")
      let expectedRules = Set(proxy.browserExceptions)
      if browserRules.isEmpty && !expectedRules.isEmpty { return .bypassChanged }
      for list in browserRules {
        if Set(list.split(separator: ";").map(String.init)) != expectedRules {
          return .bypassChanged
        }
      }
    }
    return .matched
  }

}

struct ResultText {
  let status: Int32
  let text: String
}

/// 执行本机工具，合并本次调用的环境变量，不修改系统代理。
func run(
  _ executable: String, _ args: [String], env: [String: String] = [:],
  removing keys: [String] = [], timeout: Double = 8
)
  -> ResultText
{
  let proc = Process()
  let pipe = Pipe()
  proc.executableURL = URL(fileURLWithPath: executable)
  proc.arguments = args
  proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
  proc.standardInput = FileHandle.nullDevice
  proc.standardOutput = pipe
  proc.standardError = pipe
  var vars = ProcessInfo.processInfo.environment
  for key in keys { vars.removeValue(forKey: key) }
  for (key, value) in env { vars[key] = value }
  proc.environment = vars
  do { try proc.run() } catch { return ResultText(status: -1, text: "") }
  let timer = DispatchWorkItem {
    if proc.isRunning { proc.terminate() }
  }
  DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
  let output = pipe.fileHandleForReading.readDataToEndOfFile()
  proc.waitUntilExit()
  timer.cancel()
  return ResultText(status: proc.terminationStatus, text: String(decoding: output, as: UTF8.self))
}
