import { readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { setGlobalProxyFromEnv } from 'node:http'

// node_repl reloads local ESM files between tool calls. Only this REPL owns the restore function.
const slot = Symbol.for('local.proxylaunch.node-repl.v1')
const settings = join(homedir(), 'Library', 'Application Support', 'ProxyLaunch', 'proxy.json')

export function restoreProxy() {
  const previous = globalThis[slot]
  if (previous) {
    previous.restore()
    delete globalThis[slot]
  }
  return { enabled: false, changed: Boolean(previous) }
}

export function initProxy() {
  try {
    const config = JSON.parse(readFileSync(settings, 'utf8'))
    if (config?.enabled === false) return restoreProxy()
    const { enabled, host, port, noProxy } = config
    if (enabled !== true || host !== '127.0.0.1' || !Number.isInteger(port) ||
        port < 1 || port > 65535 || typeof noProxy !== 'string') {
      throw new Error('Invalid local ProxyLaunch settings')
    }
    const url = 'http://127.0.0.1:' + port
    const key = JSON.stringify([url, noProxy])
    if (globalThis[slot]?.key === key) return { enabled: true, url, changed: false }
    restoreProxy()
    const restore = setGlobalProxyFromEnv({ HTTP_PROXY: url, HTTPS_PROXY: url, NO_PROXY: noProxy })
    globalThis[slot] = { key, restore }
    return { enabled: true, url, changed: true }
  } catch (error) {
    restoreProxy()
    throw error
  }
}
