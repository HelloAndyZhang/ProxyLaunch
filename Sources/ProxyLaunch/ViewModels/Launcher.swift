import AppKit
import Combine
import ProxyLaunchCore

enum Tone { case info, busy, caution, success }

@MainActor
final class LauncherViewModel: ObservableObject {
  // 统一处理配置变更，不依赖某个视图是否正在显示。
  @Published var library = Library.load() {
    didSet {
      guard library != oldValue else { return }
      library.save()
      refresh()
    }
  }
  @Published var message = ""
  @Published var tone = Tone.info
  @Published var candidates = [Int]()
  @Published var systemPort = ProxyService.systemPort
  @Published private var instance: NSRunningApplication?
  private var portScanStarted = false
  private var inspection: Task<Void, Never>?
  var selected: Profile? { library.profiles.first { $0.path == library.selection } }
  var busy: Bool { tone == .busy }
  var running: Bool { instance != nil }
  var client: Client? { selected?.client }

  init() {
    library.save()
    refresh()
  }

  // 只跟踪当前应用，避免其他应用的启停覆盖刚完成的检测结果。
  func processChanged(_ note: Notification) {
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app == instance || app.bundleURL?.resolvingSymlinksInPath().path == selected?.path
    else { return }
    refresh()
  }

  func refresh() {
    guard !busy else { return }
    inspection?.cancel()
    instance = client.flatMap(ProcessService.running)
    systemPort = ProxyService.systemPort
    if selected?.autoPort == false && !portScanStarted {
      portScanStarted = true
      findPorts()
    }
    report("", .info)
    guard running, let service = currentService() else { return }
    report("正在核对运行中的代理配置…", .info)
    // 连续输入端口或快速切换应用时，旧任务不能覆盖新选择的结果。
    inspection = Task {
      do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
      let result = await Task.detached { service.inspect() }.value
      guard !Task.isCancelled else { return }
      show(result)
    }
  }

  func findPorts() {
    Task {
      candidates = await Task.detached { ProxyService.candidates() }.value
    }
  }
  func scan() {
    let found = AppDiscoveryService.discover()
    let before = library.profiles.count
    library.add(found, select: false)
    let count = library.profiles.count - before
    report("发现 \(count) 个新应用。其他应用可用左下角的「添加应用」选择。", .info)
  }
  func add(_ urls: [URL]) {
    guard !busy else { return }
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
  private func report(_ text: String, _ next: Tone) {
    message = text
    tone = next
  }

  private func show(_ result: LaunchResult) {
    switch result {
    case .success(let text): report(text, .success)
    case .info(let text): report(text, .info)
    case .warning(let text): report(text, .caution)
    }
  }

  private func currentService() -> LaunchService? {
    guard let p = selected, let c = p.client else {
      report("找不到应用。请从列表移除后，在新位置重新添加。", .caution)
      return nil
    }
    guard let proxy = p.proxy(systemPort: systemPort) else {
      report(
        p.autoPort ? "未检测到系统本机代理。请关闭「跟随系统端口」，填写 HTTP 或混合端口。" : "请填写 1 到 65535 之间的端口号。", .caution)
      return nil
    }
    return LaunchService(client: c, proxy: proxy)
  }

  func perform(start: Bool) {
    guard !busy else { return }
    inspection?.cancel()
    systemPort = ProxyService.systemPort
    guard let service = currentService() else { return }
    // 使用点击按钮时展示的实例，避免“启动应用”意外变成重启。
    let target = instance
    report("正在检测代理…", .busy)
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let result =
        start
        ? service.start(restarting: target) { text in
          DispatchQueue.main.async { self.report(text, .busy) }
        } : service.diagnose()
      DispatchQueue.main.async { [self] in
        instance = client.flatMap(ProcessService.running)
        show(result)
      }
    }
  }
}
