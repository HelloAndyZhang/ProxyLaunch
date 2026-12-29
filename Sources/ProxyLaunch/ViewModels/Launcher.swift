import AppKit
import Combine
import ProxyLaunchCore

enum Activity { case launching, checking }

@MainActor
final class LauncherViewModel: ObservableObject {
  // 统一处理配置变更，不依赖某个视图是否正在显示。
  @Published var library = Library.load() {
    didSet {
      guard library != oldValue else { return }
      library.save()
      guard library.selected != oldValue.selected else { return }
      clearFeedback()
      refresh()
    }
  }
  @Published private(set) var proxyStatus: ProxyStatus?
  @Published var message = ""
  @Published var tone = Tone.info
  @Published private(set) var activity: Activity?
  @Published var candidates = [Int]()
  @Published private(set) var systemPort: Int?
  @Published private(set) var client: Client?
  @Published private(set) var nodeReplState: NodeReplHooks.State?
  private let nodeReplHooks = NodeReplHooks()
  @Published private var instance: NSRunningApplication?
  private var portScanStarted = false
  private var inspection: Task<Void, Never>?
  var running: Bool { instance != nil }

  init() {
    refresh()
  }

  // 只跟踪当前应用，避免其他应用的启停覆盖刚完成的检测结果。
  func processChanged(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app == instance || app.bundleURL?.resolvingSymlinksInPath().path == library.selection
    else { return }
    refresh()
  }

  func refresh() {
    guard activity == nil else { return }
    inspection?.cancel()
    inspection = nil
    let previous = instance
    let previousPort = systemPort
    client = library.selected?.client
    if client?.supportsCodexProxy == true {
      nodeReplState = try? nodeReplHooks.state()
    }
    instance = client.flatMap(ProcessService.running)
    systemPort = ProxyService.systemPort
    if previous != instance || previousPort != systemPort { clearFeedback() }
    if library.selected?.autoPort == false && !portScanStarted {
      portScanStarted = true
      findPorts()
    }
    guard running, let service = currentService() else {
      proxyStatus = nil
      return
    }
    inspect(service)
  }

  private func inspect(_ service: LaunchService) {
    // 连续输入端口或快速切换应用时，旧任务不能覆盖新选择的结果。
    inspection = Task {
      do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
      let result = await Task.detached { service.inspect() }.value
      guard !Task.isCancelled else { return }
      proxyStatus = result
    }
  }

  func refreshPort() async {
    refresh()
    await inspection?.value
  }

  func setNodeReplInstalled(_ installed: Bool) {
    do {
      try nodeReplHooks.setEnabled(installed)
      nodeReplState = try nodeReplHooks.state()
      report("", .info)
    } catch {
      nodeReplState = try? nodeReplHooks.state()
      report("未能更新 hooks.json。请检查文件内容、权限和其他程序的修改。", .caution)
    }
  }

  func findPorts() {
    Task {
      candidates = await Task.detached { ProxyService.candidates() }.value
    }
  }

  func add(_ urls: [URL]) {
    guard activity == nil else { return }
    let valid = urls.compactMap(AppDiscoveryService.find)
    guard !valid.isEmpty else {
      report("请选择有效的 macOS 应用，不能添加 ProxyLaunch 自身。", .caution)
      return
    }
    let before = library.profiles.count
    library.add(valid)
    let diff = library.profiles.count - before
    report(diff == 0 ? "该应用已在列表中，保留了原有设置。" : "已添加 \(diff) 个应用。", .info)
  }

  private func clearFeedback() {
    proxyStatus = nil
    report("", .info)
  }

  private func report(_ text: String, _ next: Tone) {
    message = text
    tone = next
  }

  private func show(_ result: LaunchResult) {
    switch result {
    case .status(let status): proxyStatus = running ? status : nil
    case .success(let text): report(text, .success)
    case .info(let text): report(text, .info)
    case .warning(let text): report(text, .caution)
    }
  }

  private func currentService() -> LaunchService? {
    guard let p = library.selected, let client else {
      report("找不到应用。请从列表移除后，在新位置重新添加。", .caution)
      return nil
    }
    guard let proxy = p.proxy(for: client, systemPort: systemPort) else {
      report(
        p.autoPort ? "未检测到系统本机代理。请关闭「跟随系统端口」，填写 HTTP 或混合端口。" : "请填写 1 到 65535 之间的端口号。", .caution)
      return nil
    }
    return LaunchService(client: client, proxy: proxy)
  }

  func perform(start: Bool) {
    guard activity == nil else { return }
    inspection?.cancel()
    client = library.selected?.client
    let previousPort = systemPort
    systemPort = ProxyService.systemPort
    if start || previousPort != systemPort { proxyStatus = nil }
    report("", .info)
    guard let service = currentService() else { return }
    // 使用点击按钮时展示的实例，避免“启动应用”意外变成重启。
    let target = instance
    activity = start ? .launching : .checking
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let result = start ? service.start(restarting: target) : service.diagnose()
      DispatchQueue.main.async { [self] in
        instance = client.flatMap(ProcessService.running)
        activity = nil
        if instance != target { proxyStatus = nil }
        show(result)
        if case .status = result { return }
        if running { inspect(service) }
      }
    }
  }
}
