# ProxyLaunch

在 macOS 上为不同的桌面应用设置各自的本机 HTTP 代理。使用 Swift、SwiftUI 和 AppKit 编写，面向 Apple 芯片，支持 macOS 13.3 及以上版本。运行时无需安装 Node.js 或 Python。

## 快速上手

双击打开 DMG，将 `ProxyLaunch.app` 拖到「应用程序」文件夹。复制完成后推出磁盘映像，从「应用程序」打开 ProxyLaunch。

1. 打开可信且符合单位要求的本机代理服务。ProxyLaunch 不提供代理服务器。
2. 点左下角「添加应用」，或从访达把一个或多个 `.app` 拖到窗口。列表中的应用按实际路径去重。首次使用时列表为空，以后只加载已保存的应用。
3. 在右侧确认端口。代理例外统一跟随系统。启动方式默认自动识别。
4. 在右上角点「启动应用」。应用已运行时，ProxyLaunch 会自动核对配置。如需应用更改，请保存工作后点「重新启动」。

重新启动前会先检测代理。检测通过后，ProxyLaunch 只向选中的应用实例请求正常退出，等待退出后再启动并复查配置。请在目标应用中处理保存提示。若应用拒绝退出、30 秒内未退出或实例已变化，本次重启停止，不会强制结束进程。

移除条目只删除启动器保存的选项。平时退出 ProxyLaunch 不会终止其他应用。如需恢复原来的启动方式，完全退出目标应用后直接打开它即可。

窗口默认尺寸和最小尺寸均为 710 × 440。拖动窗口边缘或角落可调整宽度和高度，macOS 会自动记住窗口位置和尺寸。

## 启动与检测

「自动识别」会为 Chrome、Edge、Brave、Chromium 和带内置 Codex CLI 的 ChatGPT、Codex 桌面客户端同时传入环境变量和 Chromium 代理参数。端口为 7897 时，内置浏览器会收到 `--proxy-server=http://127.0.0.1:7897`，代理例外跟随系统。Computer Use 操作独立的 Chrome 时，需要单独为 Chrome 配置代理。Cursor、VS Code 和其他未识别应用默认使用环境变量。

选中应用后，可在主界面「启动方式」一栏直接点选「自动识别」「环境变量」或「Chromium 参数」。设置按应用自动保存，下次从 ProxyLaunch 启动时生效。选回「自动识别」即可清除手动选择。

| 模式 | 传给应用的设置 | 检查范围 |
| --- | --- | --- |
| 环境变量 | HTTP_PROXY、HTTPS_PROXY、NO_PROXY 及小写形式 | 本机端口、目标进程是否保留设置 |
| Chromium 参数 | 上述环境变量，另加 --proxy-server 和可选的 --proxy-bypass-list | 本机端口、目标进程参数和环境 |

带 Codex 的 ChatGPT 和 Codex 桌面客户端在所有启动方式下都会额外收到 `NODE_USE_ENV_PROXY=1`。这会让支持该开关的 Node.js 进程使用环境代理，包括桌面端的 `durable` 远程会话连接。该设置也可能影响继承环境的 Node.js 子进程。其他应用保持原有行为。详见 [Node.js 环境代理说明](https://nodejs.org/api/http.html#built-in-proxy-support)。

对于带 Codex 的官方客户端，「检测代理」会验证客户端与 CLI 签名，通过 HTTPS 连接 chatgpt.com，调用内置 `codex doctor` 检测 WebSocket。该检测无法确认已登录的桌面远程会话是否建立。自动检查会核对主程序、会话后台及可识别的 Node.js 宿主进程的代理设置。旧进程缺少开关时，请保存工作后点击「重新启动」。

普通应用的检测不会访问 OpenAI。应用可以忽略代理、使用独立的网络服务或清理环境变量。macOS 也可能限制读取进程参数。看到端口或配置检测成功并不代表实际请求都经由代理。完整说明见 [使用说明](Docs/使用说明.txt)。

选中运行中的应用、切回窗口或修改配置时，ProxyLaunch 会自动核对本机进程的代理配置和启动方式。Codex 会话后台的代理缺失、地址不匹配或无法读取会优先显示。

## Computer Use 代理

带内置 Codex CLI 的 ChatGPT 和 Codex 在「启动方式」下方单独一行显示「Computer Use 代理」。开关按应用保存，默认关闭。开启后重新启动客户端，在 Codex 中操作 Chrome，再切回 ProxyLaunch 查看原有状态提示。检测仅核对 Computer Use 进程收到的环境变量。

开启后，ProxyLaunch 通过本次启动的主进程日志确认内置插件同步完成。如果窗口获得焦点又触发了同步，会等这轮同步完成。尚未看到会话选择运行路径的日志时，会为排队的同步预留 3 秒，整个启动检查最多等待 30 秒。随后，ProxyLaunch 向 Computer Use 插件 .mcp.json 的 cua_repl.env_vars 追加缺少的代理变量名，每次启动最多写入一次。地址、端口和例外仍由进程环境提供。未确认同步完成、插件版本不唯一或配置异常时，会提示并跳过写入。

关闭开关后，请重新启动客户端。ProxyLaunch 会跳过插件配置，由客户端在启动时同步内置插件并恢复默认变量列表。如果未登录或同步失败，之前追加的变量名可能暂时保留。

退出客户端时保留配置。共用同一缓存的其他进程也可能从各自环境继承代理变量。运行期间如果客户端重新生成清单，ProxyLaunch 不会自动补写，下次启动时重新检查。

## Codex 技能

开启小盾牌后，即使网页已经在 Chrome 中打开，Computer Use 的浏览器接口也可能在连接标签页或读取页面时超时。因此，[proxy-launch 技能](skills/proxy-launch/SKILL.md) 默认使用**原生应用控制**，通过 macOS 辅助功能直接操作 Chrome 窗口，复用已有登录状态查询后台、读取网页或填写表单。

操作 Chrome 无需安装 ProxyLaunch 应用，也无需调整小盾牌、TUN 或系统代理设置。

在项目根目录运行以下命令安装或更新技能，然后新建 Codex 会话。

```sh
mkdir -p "$HOME/.agents/skills"
cp -R skills/proxy-launch "$HOME/.agents/skills/"
```

可以对 Codex 说「用 `$proxy-launch` 在 Chrome 已登录的后台查看今天的订单总数」。网站能否访问仍取决于 Chrome 当前的网络和账号权限。

普通 `node_repl` 访问外网前或外网请求超时后，技能会指导 Codex 同步配置并调用 `initProxy()`。它沿用已保存的开关，只影响当前 Node 会话。Computer Use 操作 Chrome 时跳过这一步。

[Node 代理](skills/proxy-launch/references/proxy.md) 默认关闭，需要 Swift 工具链、本机 HTTP 代理和支持 `http.setGlobalProxyFromEnv` 的 Node 运行环境。在 ProxyLaunch 中添加 `/Applications/ChatGPT.app` 并配置端口后，可对 Codex 说「用 `$proxy-launch` 开启并验证 `node_repl` 代理」。

## 项目结构

项目使用 Swift Package Manager，应用、测试和发布工具均使用 Swift 编写，无第三方包依赖。

```text
ProxyLaunch/
├── Package.swift
├── Sources/
│   ├── ProxyLaunch/                   # macOS 应用
│   │   ├── App/
│   │   │   └── ProxyLaunch.swift      # 入口、窗口与菜单
│   │   ├── Views/
│   │   │   ├── Main.swift             # 主窗口
│   │   │   └── LaunchOptions.swift    # 启动方式分段选择
│   │   └── ViewModels/
│   │       └── Launcher.swift         # 界面状态和配置保存
│   └── ProxyLaunchCore/               # 代理核心模块
│       ├── Models/                    # 应用、配置、启动方式和代理规则
│       ├── Services/
│       │   ├── AppDiscovery.swift     # 应用路径校验
│       │   ├── Launch.swift           # 启动流程
│       │   ├── Process.swift          # 进程检查
│       │   └── SystemProxy.swift      # 系统代理和端口检测
│       ├── Integrations/              # 应用集成与适配
│       │   ├── Adapter.swift          # 应用适配协议和匹配入口
│       │   ├── CuaProxy.swift         # Computer Use 代理参数
│       │   └── Codex.swift            # Codex 专属逻辑
│       └── Storage/                   # 本地应用列表与偏好设置
├── Tests/
│   ├── ProxyLaunchCoreTests/          # XCTest 测试
│   └── Fixtures/                      # 用于验证启动与子进程继承的模拟客户端
├── Resources/                         # macOS 应用的 Info.plist
├── skills/proxy-launch/               # 可独立安装的 Codex 技能
├── Tools/                             # 图标生成、构建、签名与分发
└── Docs/                              # 使用说明
```

启动时，`LaunchService` 通过 `AdapterLayer` 为目标应用匹配适配器。普通应用只检查本机端口和进程配置。`CodexAdapter` 负责识别带内置 CLI 的客户端、验证签名、设置 Node.js 环境代理、运行联网诊断并检查会话后台。适配使用当前客户端内置的 `codex doctor`，诊断失败会停止本次启动。

## 本地开发

在安装了 Xcode 和 Swift 5.9 或更高版本的 Apple 芯片 Mac 上，使用 Xcode 打开 `Package.swift`，选择 `ProxyLaunch` 运行。也可以在项目根目录使用命令行。

```sh
swift build
swift run ProxyLaunch
swift test
```

默认测试在临时目录运行模拟应用，验证环境变量、Chromium 参数、正常重启和取消退出。联网测试默认跳过。已安装带 Codex 的客户端并开启本机系统代理时，可以运行以下命令，检查 HTTPS、WebSocket 及当前会话配置。测试不会退出或重启真实客户端。

```sh
PROXYLAUNCH_LIVE=1 swift test --filter LiveNetworkTests
```

## 构建与分发

```sh
swift Tools/Release.swift build
swift Tools/Release.swift package
```

`build` 构建可独立运行的 `build/ProxyLaunch.app`，包括图标、应用信息和本地签名。`package` 自动执行构建，只生成一个分发文件 `dist/ProxyLaunch-<版本号>.dmg`。版本号取自 `Resources/Info.plist`。

发布工具会检查应用的 arm64 架构、可执行权限和签名，再使用 macOS 自带的 `hdiutil` 创建并验证压缩只读镜像。镜像中包含应用、指向 `/Applications` 的快捷方式和中文使用说明。默认采用 ad hoc 本地签名，正式分发前可由团队使用 Developer ID 签名并办理 Apple 公证。
