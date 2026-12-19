#!/usr/bin/swift
import Foundation
import SystemConfiguration

// Only read the local ChatGPT profile. Do not select another app just because it is highlighted.
struct Library: Decodable {
  struct Profile: Decodable {
    let path: String
    let autoPort: Bool
    let manualPort: String
  }
  let profiles: [Profile]
}

struct Settings: Codable, Equatable {
  let enabled: Bool
  var host = "127.0.0.1"
  var port: Int?
  var noProxy = ""
}

let fm = FileManager.default
let directory = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ProxyLaunch")
let destination = directory.appendingPathComponent("proxy.json")
let mode = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data(("ProxyLaunch: " + message + "\n").utf8))
  exit(1)
}

func configuration() -> Settings {
  guard let data = UserDefaults(suiteName: "local.proxylaunch.desktop")?.data(forKey: "library"),
        let library = try? JSONDecoder().decode(Library.self, from: data),
        let profile = library.profiles.first(where: { $0.path == "/Applications/ChatGPT.app" })
  else { fail("请先在 ProxyLaunch 中添加 /Applications/ChatGPT.app。") }

  let system = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
  var port: Int?
  if profile.autoPort {
    for key in ["HTTPS", "HTTP"] {
      if (system[key+"Enable"] as? NSNumber)?.boolValue == true,
         let host = system[key+"Proxy"] as? String, ["127.0.0.1","localhost"].contains(host.lowercased()),
         let n = system[key+"Port"] as? Int, (1...65535).contains(n) {
        port = n
        break
      }
    }
  } else {
    port = Int(profile.manualPort.trimmingCharacters(in: .whitespacesAndNewlines))
  }
  guard let port, (1...65535).contains(port) else {
    fail("未找到可用端口。可在 ProxyLaunch 中关闭 ChatGPT 的「跟随系统端口」，填入本机代理端口。")
  }

  var bypass = ["localhost", "127.0.0.1", "::1", "[::1]"]
  for rule in system["ExceptionsList"] as? [String] ?? [] {
    if rule.isEmpty || rule == "<local>" { continue }
    let item = rule.hasPrefix("*.") ? String(rule.dropFirst()) : rule
    if !bypass.contains(item) { bypass.append(item) }
  }
  return Settings(enabled: true, port: port, noProxy: bypass.joined(separator: ","))
}

guard mode.isEmpty || mode == ["--enable"] || mode == ["--disable"] else {
  fail("用法 sync.swift [--enable | --disable]")
}
do {
  let current = fm.fileExists(atPath: destination.path)
    ? try JSONDecoder().decode(Settings.self, from: Data(contentsOf: destination)) : nil
  let enabled = mode.isEmpty ? current?.enabled == true : mode == ["--enable"]
  let settings = enabled ? configuration() : Settings(enabled: false)
  if current != settings {
    try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(settings).write(to: destination, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
  }
  if let port = settings.port { print("ProxyLaunch 配置已同步 127.0.0.1:\(port)") }
  else { print("ProxyLaunch 会话代理已关闭") }
} catch { fail("无法同步 proxy.json，请检查文件内容和权限。") }
