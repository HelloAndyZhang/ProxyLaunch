import AppKit
import SwiftUI

private final class Delegate: NSObject, NSApplicationDelegate {
  var window: NSWindow!

  func applicationDidFinishLaunching(_ notification: Notification) {
    let menu = NSMenu()
    let item = NSMenuItem()
    let sub = NSMenu()
    sub.addItem(
      withTitle: "退出 ProxyLaunch", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    item.submenu = sub
    menu.addItem(item)
    let edit = NSMenuItem()
    let list = NSMenu(title: "编辑")
    for (name, sel, key) in [
      ("全选", "selectAll:", "a"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("剪切", "cut:", "x"),
    ] {
      list.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
    }
    edit.submenu = list
    menu.addItem(edit)
    NSApp.mainMenu = menu
    let frame = NSRect(x: 0, y: 0, width: 710, height: 440)
    window = NSWindow(
      contentRect: frame,
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false)
    window.title = "ProxyLaunch"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    // 由 SwiftUI 提供尺寸约束，交给 AppKit 处理边缘拖动和窗口记忆。
    let content = NSHostingView(
      rootView: MainView().frame(minWidth: frame.width, minHeight: frame.height))
    content.sizingOptions = [.minSize]
    if #available(macOS 13.3, *) { content.safeAreaRegions = [] }
    window.contentView = content
    window.setFrame(frame, display: false)
    window.center()
    window.setFrameAutosaveName("ProxyLaunchMain")
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main struct ProxyLaunchApp {
  static func main() {
    let app = NSApplication.shared
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
}
