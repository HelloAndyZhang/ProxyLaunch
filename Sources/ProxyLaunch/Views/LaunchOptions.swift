import ProxyLaunchCore
import SwiftUI

/// 直接绑定当前应用的启动方式，切换时由主界面模型保存。
struct LaunchOptionsView: View {
  let client: Client?
  @Binding var mode: LaunchMode

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text("启动方式").font(.system(size: 14, weight: .semibold)).fixedSize()
        Text(hint).font(.callout).foregroundColor(.secondary)
          .multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      Picker("启动方式", selection: $mode) {
        Text("自动识别").tag(LaunchMode.automatic)
        Text("环境变量").tag(LaunchMode.environment)
        Text("Chromium 参数").tag(LaunchMode.chromium)
      }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
        .frame(maxWidth: .infinity)
    }
  }

  private var hint: String {
    switch mode {
    case .automatic:
      return mode.usesChromium(for: client)
        ? "将同时传入代理环境变量和 Chromium 代理参数。"
        : "此应用将使用环境变量设置代理。"
    case .environment:
      return "仅传入代理环境变量。"
    case .chromium:
      return "在环境变量的基础上，额外传入 Chromium 代理参数。"
    }
  }
}
