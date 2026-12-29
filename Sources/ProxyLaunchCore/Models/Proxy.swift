import Foundation

package struct Proxy: Sendable {
  package let port: Int
  let cuaProxy: Bool
  let chromium: Bool
  let exceptions: [String]
  let browserExceptions: [String]

  init(
    port: Int, bypass: String = ProxyService.systemBypass, chromium: Bool = false,
    cuaProxy: Bool = false
  ) {
    self.cuaProxy = cuaProxy
    self.port = port
    self.chromium = chromium
    let rules = bypass.components(separatedBy: CharacterSet(charactersIn: ",，;； \n\t\r"))
      .filter { !$0.isEmpty }
    // NO_PROXY 无法表达 <local>。转换后去重，保留系统规则顺序。
    func unique(_ values: [String]) -> [String] {
      var seen = Set<String>()
      return values.filter { seen.insert($0).inserted }
    }
    exceptions = unique(rules.filter { $0 != "<local>" }
      .map { $0.hasPrefix("*.") ? String($0.dropFirst()) : $0 })
    browserExceptions = chromium ? unique(rules.map { $0 == "::1" ? "[::1]" : $0 }) : []
  }
  var url: String { "http://127.0.0.1:\(port)" }
  static func parse(_ s: String) -> Int? {
    guard let n = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)), (1...65535).contains(n)
    else { return nil }
    return n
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
