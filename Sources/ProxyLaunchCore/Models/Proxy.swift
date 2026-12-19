import Foundation

package struct Proxy: Sendable {
  package let port: Int
  let bypass: String
  let chromium: Bool
  init(
    port: Int, bypass: String = ProxyService.systemBypass, chromium: Bool = false
  ) {
    self.port = port
    self.bypass = bypass
    self.chromium = chromium
  }
  var url: String { "http://127.0.0.1:\(port)" }
  static func parse(_ s: String) -> Int? {
    guard let n = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)), (1...65535).contains(n)
    else { return nil }
    return n
  }
  private var rules: [String] {
    var seen = Set<String>()
    return bypass.components(separatedBy: CharacterSet(charactersIn: ",，;； \n\t\r"))
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }
  var exceptions: [String] {
    // NO_PROXY 无法表达 <local>，仅给 Chromium 保留该规则。
    var seen = Set<String>()
    return rules.filter { $0 != "<local>" }
      .map { $0.hasPrefix("*.") ? String($0.dropFirst()) : $0 }
      .filter { seen.insert($0).inserted }
  }
  var browserExceptions: [String] {
    chromium ? rules.map { $0 == "::1" ? "[::1]" : $0 } : []
  }
  var env: [String: String] {
    let list = exceptions.joined(separator: ",")
    return [
      "HTTP_PROXY": url, "HTTPS_PROXY": url, "http_proxy": url, "https_proxy": url,
      "NO_PROXY": list, "no_proxy": list,
    ]
  }
  var appArguments: [String] {
    guard chromium else { return [] }
    var flags = ["--proxy-server=" + url]
    let list = browserExceptions.joined(separator: ";")
    if !list.isEmpty { flags.append("--proxy-bypass-list=" + list) }
    return flags
  }
}
