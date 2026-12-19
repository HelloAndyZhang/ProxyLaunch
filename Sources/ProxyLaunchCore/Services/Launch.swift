import AppKit

package enum LaunchResult: Equatable, Sendable {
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
  package func inspect() -> LaunchResult {
    report(state(), launched: false)
  }

  package func diagnose() -> LaunchResult {
    guard ProxyService.listening(on: proxy.port) else {
      return .warning("本机端口 \(proxy.port) 未监听。请启动代理软件并核对 HTTP 或混合端口。")
    }
    return adapter?.diagnose(proxy: proxy) ?? .success("本机端口 \(proxy.port) 正在监听。此项只检查端口，不验证应用实际联网。")
  }

  /// 先验证代理，再请求退出。网络诊断失败时保留原进程。
  package func start(restarting target: NSRunningApplication?, progress: (String) -> Void)
    -> LaunchResult
  {
    let check = diagnose()
    guard case .success = check else { return check }
    return openAndCheck(restarting: target, progress: progress)
  }

  /// 仅在后台线程等待，主线程继续处理系统的退出事件和保存对话框。
  func openAndCheck(
    restarting target: NSRunningApplication?, timeout: TimeInterval = 30,
    progress: (String) -> Void
  ) -> LaunchResult {
    guard !ProcessService.competing(client) else { return report(.other, launched: false) }
    if let target {
      // 诊断期间应用可能已自行重启。只向用户点击时选中的那个实例发送退出请求。
      guard !target.isTerminated, ProcessService.instances(client) == [target] else {
        return .warning("运行实例已变化或存在多个实例，已取消重新启动。")
      }
      progress("正在等待应用退出，请处理应用中的保存提示…")
      guard target.terminate() else { return .warning("应用未接受退出请求，已取消重新启动。") }
      let deadline = ProcessInfo.processInfo.systemUptime + timeout
      while !target.isTerminated {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          return .warning("应用未在规定时间内退出，已停止重新启动。请检查应用的保存提示。")
        }
        Thread.sleep(forTimeInterval: 0.1)
      }
    }
    guard !ProcessService.competing(client) else { return report(.other, launched: false) }
    guard ProcessService.running(client) == nil else {
      return .info("应用已在运行，未重复启动。请确认当前配置。")
    }
    progress("正在启动应用并检查代理配置…")
    guard launch() else { return .warning("启动失败。请确认应用可以从访达正常打开。") }

    var result = state()
    for _ in 0..<30 {
      switch result {
      case .pending, .absent:
        Thread.sleep(forTimeInterval: 0.5)
        result = state()
      default: return report(result, launched: true)
      }
    }
    return report(result, launched: true)
  }

  func report(_ state: SessionState, launched: Bool) -> LaunchResult {
    switch state {
    case .matched: return .success(adapter?.matchedMessage ?? "已确认应用收到代理设置。实际流量是否使用代理，取决于应用自身。")
    case .pending(let message): return .info(message)
    case .issue(let message): return .warning(message)
    case .bypassChanged: return .info("代理地址匹配，仅代理例外有变化。下次通过 ProxyLaunch 启动时会应用新例外。")
    case .proxyMissing:
      return .warning(
        launched
          ? "应用已启动，但没有保留完整的代理设置。请检查应用是否支持当前启动方式。"
          : "应用未收到完整的代理设置。请保存工作后点击「重新启动」。")
    case .proxyMismatch: return .warning("代理地址或端口与当前配置不一致。请确认端口，保存工作后点击「重新启动」。")
    case .modeMismatch:
      // 刚启动后仍不匹配时，避免提示用户反复重启。
      if launched { return .warning("应用已启动，但启动参数与所选方式不一致。请确认应用是否支持该方式。") }
      return .info("启动方式已变更，重新启动应用后生效。")
    case .unreadable: return .warning("无法读取进程的代理设置。请在代理软件的连接记录中核对实际流量。")
    case .other: return .warning("另一个位置的同名应用正在运行。请先退出它再试。")
    case .absent: return .warning("未检测到目标进程。请检查应用是否正常打开。")
    }
  }
}

extension LaunchService {
  package init(client: Client, proxy: Proxy) {
    self.init(client: client, proxy: proxy, adapter: AdapterLayer.match(client))
  }
}
