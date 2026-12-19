# 普通 `node_repl` 的代理设置

## 同步与加载

普通 `node_repl` 访问外网前、外网请求超时后或代理端口变更后，都执行下面的同步和初始化。若超时导致 REPL 重置，在新会话里重新加载。纯本地任务超时无需初始化代理。

先在终端同步 ProxyLaunch 中 `/Applications/ChatGPT.app` 的配置。开关与端口保存在 `~/Library/Application Support/ProxyLaunch/proxy.json`，跨会话沿用。首次使用默认关闭，只有用户要求开启或关闭时才分别附加 `--enable` 或 `--disable`。

```sh
/usr/bin/swift "$HOME/.agents/skills/proxy-launch/scripts/sync.swift"
```

同步成功后，在发起请求的普通 `node_repl` 里执行以下代码。它只影响当前 Node 会话，不会传给其他会话、Chrome 或 `cua_repl`。

```js
{
  const { pathToFileURL } = await import('node:url')
  const module = await import(pathToFileURL(nodeRepl.homeDir + '/.agents/skills/proxy-launch/scripts/proxy.mjs').href)
  nodeRepl.write(module.initProxy())
}
```

检查返回结果。`enabled: true` 表示代理设置已加载，核对 `url` 与同步的地址是否一致。`changed: false` 表示配置未变。`enabled: false` 表示当前未启用技能代理。

代理设置适用于默认的 `fetch`、`http.get` 和 `https.get`。显式 Agent 或自定义 dispatcher 可能使用独立的网络路径。初始化成功本身不能证明流量走向。只有用户要求验证时才额外测试公开站点，可用默认 `https.get` 查看响应套接字的 `remoteAddress` 和 `remotePort`，避免记录请求内容。

## 外网请求超时后

重新执行上述两步。若代理已启用，核对本机代理端口是否可达，再对无副作用的读取请求重试一次。仍超时就报告失败阶段，不循环重试。写入、提交等操作可能已经送达，先查询结果再决定是否重试。仅凭超时不能确定代理故障。

## 普通 node_repl 的关闭与故障

持久停用时执行带 --disable 的同步命令并在当前 REPL 再调用 initProxy()，其他存活会话需各自重载或重置。若仅本次要恢复原设置，用上方代码将 module.initProxy() 换成 module.restoreProxy()，无需更改开关。

同步失败时恢复当前会话原设置并说明原因，避免使用旧端口。用户要求经代理时，如已停用、初始化失败、沙箱拒绝或代理无法连接，停止相应请求并说明情况，不要静默切换到直连。系统例外中的 CIDR 和 <local> 在 Node 中可能无法完全生效。内网或明确要求直连的任务，先恢复原设置，按用户指定的网络路径执行。
