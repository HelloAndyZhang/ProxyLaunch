import Foundation
import SystemConfiguration

/// 每次刷新读取当前网络配置，不把系统例外写入单个应用的偏好。
package enum ProxyService {
  package static var systemBypass: String {
    let settings = SCDynamicStoreCopyProxies(nil) as? [String: Any]
    var rules = settings?["ExceptionsList"] as? [String] ?? []
    if settings?["ExcludeSimpleHostnames"] as? Bool == true && !rules.contains("<local>") {
      rules.append("<local>")
    }
    return rules.joined(separator: ", ")
  }
  package static var systemPort: Int? {
    guard let config = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return nil }
    for key in ["HTTPS", "HTTP"] {
      if (config[key + "Enable"] as? NSNumber)?.boolValue == true,
        let host = config[key + "Proxy"] as? String,
        ["127.0.0.1", "localhost"].contains(host.lowercased()),
        let number = config[key + "Port"] as? Int, (1...65535).contains(number)
      {
        return number
      }
    }
    return nil
  }
  static func listening(on port: Int) -> Bool {
    run("/usr/bin/nc", ["-z", "-w", "1", "127.0.0.1", String(port)], timeout: 2).status == 0
  }
  package static func candidates() -> [Int] {
    [7897, 7890, 7899, 10809, 1087, 8080].filter { listening(on: $0) }
  }
}
