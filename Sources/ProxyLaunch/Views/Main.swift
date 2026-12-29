import AppKit
import ProxyLaunchCore
import SwiftUI
import UniformTypeIdentifiers

private let blue = Color(red: 0.05, green: 0.39, blue: 0.87)

private struct RefreshArrow: View {
  let spinning: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var angle = 0.0

  var body: some View {
    Image(systemName: "arrow.clockwise")
      .rotationEffect(.degrees(angle))
      .task(id: spinning && !reduceMotion) {
        guard spinning, !reduceMotion else { return }
        // 每次只安排一圈，任务结束时让当前这一圈自然转完。
        while !Task.isCancelled {
          withAnimation(.linear(duration: 0.65)) { angle += 360 }
          try? await Task.sleep(for: .milliseconds(650))
        }
      }
  }
}

private struct RefreshButton: View {
  let action: @MainActor () async -> Void
  @State private var refreshing = false

  var body: some View {
    Button { refreshing = true } label: {
      RefreshArrow(spinning: refreshing)
    }
    .buttonStyle(.plain)
    .disabled(refreshing)
    .task(id: refreshing) {
      guard refreshing else { return }
      await action()
      refreshing = false
    }
  }
}

/// 统一操作按钮的尺寸，窗口失去焦点时仍保留主按钮的颜色。
private struct ActionStyle: ButtonStyle {
  let primary: Bool
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: primary ? 9 : 7)
    return configuration.label
      .font(.system(size: 13, weight: primary ? .medium : .regular))
      .foregroundColor(primary ? .white : .primary)
      .padding(.horizontal, primary ? 15 : 11).frame(height: primary ? 31 : 25)
      .background(
        shape.fill(primary ? blue : Color(nsColor: .controlBackgroundColor))
          .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
      )
      .overlay(shape.stroke(Color.primary.opacity(0.105), lineWidth: 0.7))
      .contentShape(shape)
      .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.55)
  }
}
private struct Tile: View {
  let path: String
  let size: CGFloat
  var body: some View {
    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
      .frame(width: size, height: size)
  }
}

private struct StatusIcon: View {
  let tone: Tone
  var body: some View {
    switch tone {
    case .success: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
    case .caution: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
    case .info: Image(systemName: "info.circle")
    }
  }
}

struct MainView: View {
  @Environment(\.colorScheme) private var scheme
  private var muted: Color { scheme == .dark ? .secondary : Color(white: 0.39) }
  private var sidebarColor: Color {
    scheme == .dark ? Color(white: 0.14) : Color(red: 0.927, green: 0.936, blue: 0.951)
  }
  private var windowColor: Color {
    scheme == .dark
      ? Color(nsColor: .windowBackgroundColor) : Color(red: 0.967, green: 0.969, blue: 0.976)
  }
  @StateObject private var model = LauncherViewModel()
  @State private var targeted = false
  @State private var removePath: String?

  var body: some View {
    HStack(spacing: 0) {
      sidebar.frame(width: 192).frame(maxHeight: .infinity).background(sidebarColor)
      Rectangle().fill(Color.primary.opacity(0.105)).frame(width: 0.7)
      if let p = model.library.selected {
        VStack(alignment: .leading, spacing: 0) {
          heading(p)
          controls(p).padding(.top, 20)
          if !model.message.isEmpty {
            feedback.padding(.top, 15).padding(.leading, 3)
          }
          Spacer(minLength: 0)
        }.padding(.horizontal, 24).padding(.top, 30).frame(
          maxWidth: .infinity, maxHeight: .infinity
        )
      } else {
        VStack(spacing: 14) {
          Image(systemName: "plus.app").font(.system(size: 38)).foregroundColor(blue)
          Text("添加第一个应用").font(.title2.bold())
          Text("从访达拖入 .app，或从应用程序文件夹中选择。").foregroundColor(muted)
          Button("选择应用…", action: choose).buttonStyle(.borderedProminent)
          if !model.message.isEmpty { Text(model.message).foregroundColor(muted) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .disabled(model.activity != nil)
      .foregroundColor(scheme == .dark ? .primary : Color(white: 0.12))
      .background(windowColor).ignoresSafeArea()
      .overlay(
        RoundedRectangle(cornerRadius: 14).stroke(targeted ? blue : Color.clear, lineWidth: 3)
          .allowsHitTesting(false)
      )
      .onDrop(of: [UTType.fileURL], isTargeted: $targeted, perform: drop)
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in model.refresh() }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.didTerminateApplicationNotification)
      ) { model.processChanged($0) }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.didLaunchApplicationNotification)
      ) { model.processChanged($0) }
      .alert(
        "从列表移除应用？",
        isPresented: Binding(get: { removePath != nil }, set: { if !$0 { removePath = nil } })
      ) {
        Button("取消", role: .cancel) {}
        Button("移除", role: .destructive) { if let path = removePath { model.library.remove(path) } }
      } message: {
        Text("仅移除 ProxyLaunch 中的配置，磁盘上的应用会保留。")
      }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(
          width: 48, height: 48)
        VStack(alignment: .leading, spacing: 2) {
          Text("ProxyLaunch").font(.system(size: 16, weight: .bold))
          if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String
          {
            Text("v\(version)").font(.system(size: 12)).foregroundColor(muted)
          }
        }
      }.padding(.horizontal, 14).padding(.top, 30)
      Text("应用列表").font(.system(size: 12, weight: .medium))
        .foregroundColor(muted).padding(.horizontal, 19).padding(.top, 13).padding(.bottom, 8)
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(model.library.profiles) { p in
              let active = p.id == model.library.selection
              Button {
                if active { model.refresh() } else { model.library.selection = p.path }
              } label: {
                HStack(spacing: 9) {
                  Tile(path: p.path, size: 26)
                  Text(URL(fileURLWithPath: p.path).deletingPathExtension().lastPathComponent)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.tail)
                  Spacer(minLength: 2)
                }.padding(.horizontal, 10).frame(height: 36)
                  .background(
                    RoundedRectangle(cornerRadius: 8).fill(
                      active ? blue.opacity(scheme == .dark ? 0.42 : 0.13) : .clear)
                  )
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).id(p.path).help(p.path)
                .contextMenu { Button("从列表移除…") { removePath = p.path } }
            }
          }.padding(.horizontal, 9)
        }.onChange(of: model.library.selection) { id in reader.scrollTo(id) }
          .onAppear { reader.scrollTo(model.library.selection) }
      }
      Rectangle().fill(Color.primary.opacity(0.105)).frame(height: 0.7)
      HStack {
        Button(action: choose) {
          HStack(spacing: 7) {
            Image(systemName: "plus").fontWeight(.medium)
            Text("添加应用")
          }.contentShape(Rectangle())
        }.keyboardShortcut(
          "o", modifiers: .command)
        Spacer()
        Button {
          removePath = model.library.selection
        } label: {
          Image(systemName: "minus").foregroundColor(muted)
        }.disabled(model.library.selected == nil)
          .help("从列表移除").accessibilityLabel("从列表移除")
      }.buttonStyle(.plain).font(.system(size: 13)).padding(.horizontal, 19).frame(height: 49)
    }
  }

  private func heading(_ p: Profile) -> some View {
    HStack(spacing: 10) {
      Tile(path: p.path, size: 48).help(p.path)
      VStack(alignment: .leading, spacing: 4) {
        Text(model.client?.name ?? "应用已移动").font(.system(size: 21, weight: .semibold))
          .lineLimit(1).help(p.path)
        HStack(spacing: 6) {
          Circle().fill(model.running ? Color.green : muted.opacity(0.5)).frame(width: 7, height: 7)
          Text(model.running ? "运行中" : "未启动")
          if model.running, let status = model.proxyStatus {
            Text("·").accessibilityHidden(true)
            HStack(spacing: 4) {
              StatusIcon(tone: status.tone)
              Text(status.title)
            }
            .help(status.detail ?? status.title)
          }
        }
        .font(.callout).foregroundColor(muted).lineLimit(1)
      }
      Spacer(minLength: 8)
      // 重启会请求退出当前进程，输入端口时按回车不能触发重启。
      Button {
        model.perform(start: true)
      } label: {
        HStack(spacing: 6) {
          if model.running || model.activity == .launching {
            RefreshArrow(spinning: model.activity == .launching)
          } else {
            Image(systemName: "play.fill")
          }
          Text(model.running ? "重新启动" : "启动应用")
        }
      }.buttonStyle(ActionStyle(primary: true)).fixedSize()
        .keyboardShortcut(model.running ? nil : .defaultAction)
        .help(model.running ? "请先保存工作。代理检测通过后会请求应用正常退出并重新启动。" : "使用当前代理设置启动应用")
    }
  }

  private func field<V>(_ key: WritableKeyPath<Profile, V>, _ p: Profile) -> Binding<V> {
    Binding(
      get: {
        model.library.profiles.first(where: { $0.id == p.id })?[keyPath: key] ?? p[keyPath: key]
      },
      set: { v in
        if let index = model.library.profiles.firstIndex(where: { $0.id == p.id }) {
          model.library.profiles[index][keyPath: key] = v
        }
      })
  }
  private func controls(_ p: Profile) -> some View {
    VStack(alignment: .leading, spacing: model.client?.supportsCodexProxy == true ? 12 : 16) {
      VStack(alignment: .leading, spacing: 11) {
        HStack {
          Text("本机 HTTP 代理").font(.system(size: 14, weight: .semibold))
          Spacer()
          Toggle("跟随系统端口", isOn: field(\.autoPort, p))
            .toggleStyle(.switch).tint(blue).controlSize(.small).font(.callout).foregroundColor(
              muted)
        }
        HStack(spacing: 10) {
          if p.autoPort {
            Text(verbatim: model.systemPort.map { "127.0.0.1:\($0)" } ?? "未检测到本机代理")
              .font(.system(size: 14, weight: .medium, design: .monospaced))
              .foregroundColor(model.systemPort == nil ? .orange : .primary)
            RefreshButton(action: model.refreshPort)
              .foregroundColor(muted).help("刷新系统代理端口")
              .accessibilityLabel("刷新系统代理端口")
          } else {
            HStack(spacing: 3) {
              Text("127.0.0.1:").font(.system(.body, design: .monospaced))
              TextField("端口", text: field(\.manualPort, p)).textFieldStyle(.roundedBorder)
                .frame(width: 72)
            }
            Menu("候选端口") {
              ForEach(model.candidates, id: \.self) { n in
                Button(String(n)) { field(\.manualPort, p).wrappedValue = String(n) }
              }
              if model.candidates.isEmpty { Text("未发现监听端口") }
              Divider()
              Button("重新查找") { model.findPorts() }
            }.fixedSize()
          }
          Spacer()
          Button {
            model.perform(start: false)
          } label: {
            Text("检测代理")
              .opacity(model.activity == .checking ? 0 : 1)
              .overlay {
                if model.activity == .checking { ProgressView().controlSize(.small) }
              }
          }.buttonStyle(ActionStyle(primary: false))
            .accessibilityLabel("检测代理")
        }.frame(height: 25)
      }
      settingsDivider
      LaunchOptionsView(client: model.client, mode: field(\.launchMode, p))
      if model.client?.supportsCodexProxy == true {
        settingsDivider
        HStack {
          Text("Computer Use 代理").font(.system(size: 14, weight: .semibold))
          Spacer()
          Toggle("Computer Use 代理", isOn: field(\.cuaProxy, p))
            .labelsHidden().toggleStyle(.switch).tint(blue).controlSize(.small)
            .accessibilityHint("按应用保存，下次启动生效")
        }
        .help("按应用保存。更改后请重新启动正在运行的客户端。关闭后，客户端会在同步插件时恢复默认变量列表。")
        settingsDivider
        HStack {
          Text("node_repl 代理").font(.system(size: 14, weight: .semibold))
          Spacer()
          nodeReplControls
        }
      }
    }.padding(18).background(
      RoundedRectangle(cornerRadius: 13).fill(Color(nsColor: .controlBackgroundColor))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.105), lineWidth: 0.8))
  }

  private var settingsDivider: some View {
    Rectangle().fill(Color.primary.opacity(0.105)).frame(height: 1)
  }

  private var nodeReplControls: some View {
    let remove = Button("移除") { model.setNodeReplInstalled(false) }
      .help("移除全局的 ProxyLaunch 代理钩子，保留其他钩子")
    return HStack(spacing: 10) {
      switch model.nodeReplState {
      case .absent:
        Button("安装") { model.setNodeReplInstalled(true) }
          .buttonStyle(ActionStyle(primary: false))
          .help("为共用此配置目录的 Codex 客户端和 CLI 安装代理钩子")
      case .installed:
        remove.buttonStyle(ActionStyle(primary: false))
      case .incomplete:
        Text("配置不完整").foregroundColor(.orange)
          .help("部分钩子仍可能运行。请修复或移除剩余的代理钩子。")
        Button("修复") { model.setNodeReplInstalled(true) }
          .buttonStyle(ActionStyle(primary: false))
          .help("补齐缺失的钩子、还原已修改的定义，并移除重复项")
        remove.buttonStyle(.plain).foregroundColor(muted)
      case nil:
        Label("读取失败", systemImage: "exclamationmark.triangle.fill")
          .foregroundColor(.orange)
          .help("无法读取 hooks.json，请检查文件内容和权限。")
      }
    }
    .font(.callout).frame(height: 25)
  }

  private var feedback: some View {
    HStack(alignment: .top, spacing: 6) {
      StatusIcon(tone: model.tone).foregroundColor(muted)
      Text(model.message)
        .font(.callout).foregroundColor(muted).fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        // 文案变化时重建可选文本，避免沿用上一条消息的选区和绘制状态。
        .id(model.message)
      Spacer(minLength: 0)
    }.frame(minHeight: 32, alignment: .top)
  }
  private func choose() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.applicationBundle]
    panel.prompt = "添加"
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    if panel.runModal() == .OK { model.add(panel.urls) }
  }
  private func drop(_ items: [NSItemProvider]) -> Bool {
    guard model.activity == nil else { return false }
    for item in items {
      item.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
        guard let data = data, let url = URL(dataRepresentation: data, relativeTo: nil) else {
          return
        }
        DispatchQueue.main.async { model.add([url]) }
      }
    }
    return true
  }

}
