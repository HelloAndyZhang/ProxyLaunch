import AppKit

package enum Tone: Equatable, Sendable { case info, caution, success }

package struct ProxyStatus: Equatable, Sendable {
  package let title: String
  package let tone: Tone
  package var detail: String? = nil
}

package enum LaunchResult: Equatable, Sendable {
  case status(ProxyStatus)
  case success(String)
  case info(String)
  case warning(String)
}

/// 每次操作固定使用一份代理配置和同一个适配对象，避免检测和启动的参数不同。
package struct LaunchService: Sendable {
  let client: Client
  let proxy: Proxy
  let adapter: (any AppAdapter)?

  var environment: [String: String] {
    adapter?.environment(for: proxy) ?? proxy.env
  }

  func launch() -> Bool {
    let args = environment.sorted(by: { $0.key < $1.key }).flatMap {
      ["--env", $0.key + "=" + $0.value]
    }
    let flags = proxy.appArguments
    // 从终端启动时，open 也会继承父进程环境。专用开关只允许由当前适配器通过 --env 传入。
    return run(
      "/usr/bin/open", args + ["-a", client.app.path] + (flags.isEmpty ? [] : ["--args"] + flags),
      removing: AdapterLayer.environmentKeys, timeout: 15
    ).status == 0
  }

  func state() -> SessionState {
    if ProcessService.competing(client) { return .other }
    guard let root = ProcessService.running(client)?.processIdentifier else { return .absent }
    let process = ProcessService(proxy: proxy)
    return adapter?.session(root: root, process: process) ?? process.inspect(root)
  }

  /// 自动检查只读取本机进程。选中应用、编辑端口时不触发联网诊断。
  package func inspect() -> ProxyStatus {
    status(for: state())
  }

  package func diagnose() -> LaunchResult {
    guard ProxyService.listening(on: proxy.port) else {
      return .warning("本机端口 \(proxy.port) 未监听。请启动代理软件并核对 HTTP 或混合端口。")
    }
    return adapter?.diagnose(proxy: proxy) ?? .success("本机端口 \(proxy.port) 正在监听。此项只检查端口，不验证应用实际联网。")
  }

  /// 先验证代理，再请求退出。网络诊断失败时保留原进程。
  package func start(restarting target: NSRunningApplication?) -> LaunchResult {
    let check = diagnose()
    guard case .success = check else { return check }
    return openAndCheck(restarting: target)
  }

  /// 仅在后台线程等待，主线程继续处理系统的退出事件和保存对话框。
  func openAndCheck(
    restarting target: NSRunningApplication?, timeout: TimeInterval = 30
  ) -> LaunchResult {
    if let target {
      guard !ProcessService.competing(client) else { return launchResult(.other) }
      // 诊断期间应用可能已自行重启。只向用户点击时选中的那个实例发送退出请求。
      guard !target.isTerminated, ProcessService.instances(client) == [target] else {
        return .warning("运行实例已变化或存在多个实例，已取消重新启动。")
      }
      guard target.terminate() else { return .warning("应用未接受退出请求，已取消重新启动。") }
      let deadline = ProcessInfo.processInfo.systemUptime + timeout
      while !target.isTerminated {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          return .warning("应用未在规定时间内退出，已停止重新启动。请检查应用的保存提示。")
        }
        Thread.sleep(forTimeInterval: 0.1)
      }
    }
    guard !ProcessService.competing(client) else { return launchResult(.other) }
    guard ProcessService.running(client) == nil else {
      return .info("应用已在运行，未重复启动。请确认当前配置。")
    }
    let start = Date()
    guard launch() else { return .warning("启动失败。请确认应用可以从访达正常打开。") }

    // 关闭时由客户端在启动同步中恢复清单，ProxyLaunch 不读写插件文件。
    if proxy.cuaProxy, let codex = adapter as? CodexAdapter {
      // 启动检查只等待本次插件同步完成，后续状态检查不执行配置操作。
      let deadline = ProcessInfo.processInfo.systemUptime + timeout
      let startup = CuaStartup(since: start)
      while true {
        if ProcessService.competing(client) { return launchResult(.other) }
        if let app = ProcessService.running(client), startup.ready(pid: app.processIdentifier) {
          guard !app.isTerminated, codex.configureCua() else {
            return .warning("未能配置 Computer Use 代理，请检查插件版本和目录权限。")
          }
          break
        }
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          return .warning("未确认本次内置插件同步完成，未写入 Computer Use 代理变量。")
        }
        Thread.sleep(forTimeInterval: 0.2)
      }
    }

    var result = state()
    for _ in 0..<30 {
      switch result {
      case .pending, .absent:
        Thread.sleep(forTimeInterval: 0.5)
        result = state()
      default: return launchResult(result)
      }
    }
    return launchResult(result)
  }

  func status(for state: SessionState) -> ProxyStatus {
    switch state {
    case .cuaPending:
      return ProxyStatus(title: "等待 Computer Use 进程启动", tone: .info)
    case .cuaMissing:
      return ProxyStatus(
        title: "Computer Use 代理未生效", tone: .caution,
        detail: "请检查 Computer Use 插件是否兼容，其他进程的代理设置不受影响。")
    case .matched: return ProxyStatus(title: "代理配置正常", tone: .success)
    case .pending(let message):
      return ProxyStatus(title: "等待会话启动", tone: .info, detail: message)
    case .issue(let message):
      return ProxyStatus(title: "代理设置不完整", tone: .caution, detail: message)
    case .bypassChanged:
      return ProxyStatus(
        title: "代理例外已变更", tone: .info, detail: "下次通过 ProxyLaunch 启动时会应用新例外。")
    case .proxyMissing: return ProxyStatus(title: "未使用当前代理配置", tone: .caution)
    case .proxyMismatch: return ProxyStatus(title: "代理配置已变更", tone: .caution)
    case .modeMismatch:
      return ProxyStatus(title: "启动方式已变更", tone: .info, detail: "重新启动应用后生效。")
    case .unreadable: return ProxyStatus(title: "暂时无法获取代理配置", tone: .info)
    case .other:
      return ProxyStatus(title: "同名应用正在运行", tone: .caution, detail: "请先退出另一个位置的同名应用。")
    case .absent: return ProxyStatus(title: "未检测到目标进程", tone: .caution)
    }
  }

  // 启动后仍有异常时保留具体原因，避免提示用户反复重启。
  func launchResult(_ state: SessionState) -> LaunchResult {
    switch state {
    case .issue(let message): return .warning(message)
    case .proxyMissing:
      return .warning("应用已启动，但没有保留完整的代理设置。请检查应用是否支持当前启动方式。")
    case .proxyMismatch: return .warning("应用已启动，但代理地址或端口与当前配置不一致。请核对代理设置。")
    case .modeMismatch: return .warning("应用已启动，但启动参数与所选方式不一致。请确认应用是否支持该方式。")
    case .other: return .warning("另一个位置的同名应用正在运行。请先退出它再试。")
    case .absent: return .warning("未检测到目标进程。请检查应用是否正常打开。")
    default: return .status(status(for: state))
    }
  }
}

extension LaunchService {
  package init(client: Client, proxy: Proxy) {
    self.init(client: client, proxy: proxy, adapter: AdapterLayer.match(client))
  }
}
