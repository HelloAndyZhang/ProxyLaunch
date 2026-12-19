import AppKit

/// 模拟用户第一次在保存对话框中取消退出，第二次允许正常退出。
final class QuitDelegate: NSObject, NSApplicationDelegate {
  private var cancelled = false
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if cancelled { return .terminateNow }
    cancelled = true
    return .terminateCancel
  }
}

if CommandLine.arguments.contains("app-server") {
  Thread.sleep(forTimeInterval: 4)
} else if CommandLine.arguments.contains("--cancel-first-quit") {
  let app = NSApplication.shared
  let delegate = QuitDelegate()
  app.delegate = delegate
  DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(0) }
  withExtendedLifetime(delegate) { app.run() }
} else {
  let worker = Process()
  worker.executableURL = Bundle.main.executableURL!.deletingLastPathComponent()
    .appendingPathComponent("fixture-worker")
  worker.arguments = ["app-server"]
  try worker.run()
  worker.waitUntilExit()
}
