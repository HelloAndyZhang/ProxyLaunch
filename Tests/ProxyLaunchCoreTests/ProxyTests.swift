import AppKit
import XCTest

@testable import ProxyLaunchCore

final class ProxyTests: XCTestCase {
  func testSessionClassification() {
    let rules = "localhost,example.test"
    let proxy = Proxy(port: 7890, bypass: rules)
    let chrome = Proxy(port: 7890, bypass: rules, chromium: true)
    let variables = proxy.env.map { $0.key + "=" + $0.value }.joined(separator: " ")
    let args = chrome.appArguments.joined(separator: " ")
    let configured = variables + " " + args
    let changed = variables + " " + chrome.appArguments[0] + " --proxy-bypass-list=old.test"
    let noProxySetting = "HTTP_PROXY=" + proxy.url + " HTTPS_PROXY=" + proxy.url
    let reordered =
      noProxySetting + " NO_PROXY=" + proxy.exceptions.reversed().joined(separator: ",")
    XCTAssert(ProcessService(proxy: proxy).classify("app") == .unreadable)
    XCTAssert(
      ProcessService(proxy: proxy).classify("app HOME=/Users/test PATH=/bin") == .proxyMissing)
    XCTAssert(ProcessService(proxy: proxy).classify("HTTP_PROXY=" + proxy.url) == .proxyMissing)
    XCTAssert(ProcessService(proxy: proxy).classify(variables) == .matched)
    XCTAssert(ProcessService(proxy: proxy).classify(reordered) == .matched)
    XCTAssert(ProcessService(proxy: proxy).classify(noProxySetting) == .bypassChanged)
    XCTAssert(
      ProcessService(proxy: proxy).classify(variables + " no_proxy=old.test") == .bypassChanged)
    XCTAssert(
      ProcessService(proxy: proxy).classify(variables + " https_proxy=http://127.0.0.1:8888")
        == .proxyMismatch)
    XCTAssert(ProcessService(proxy: chrome).classify(configured) == .matched)
    XCTAssert(ProcessService(proxy: chrome).classify(changed) == .bypassChanged)
    XCTAssert(ProcessService(proxy: chrome).classify(variables) == .modeMismatch)
    XCTAssert(ProcessService(proxy: proxy).classify(configured) == .modeMismatch)
    XCTAssert(ProcessService(proxy: chrome).classify(variables, backend: true) == .matched)
    XCTAssert(
      ProcessService(proxy: chrome).classify(variables + " --proxy-server=http://127.0.0.1:8888")
        == .proxyMismatch)
  }

  func testPortAndEnvironment() {
    for bad in ["0", "-1", "abc", "65536", "7890;whoami", "123.5"] {
      XCTAssert(Proxy.parse(bad) == nil)
    }
    for value in [1, 7890, 7897, 65535] { XCTAssert(Proxy.parse(String(value)) == value) }
    let sample = Proxy(port: 7890, bypass: "localhost,127.0.0.1")
    XCTAssert(sample.env["HTTPS_PROXY"] == "http://127.0.0.1:7890")
    XCTAssert(sample.env["no_proxy"]?.contains("127.0.0.1") == true)
  }

  func testLaunchModes() {
    XCTAssert(AppDiscoveryService.find(Bundle.main.bundleURL) == nil)
    let browserIDs = [
      "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "org.chromium.Chromium",
    ]
    for id in browserIDs { XCTAssert(LaunchMode.usesBrowserFlags(bundleID: id)) }
    for id in [
      "com.openai.codex", "com.microsoft.VSCode", "com.example.custom", "com.google.Chrome.fake",
    ] {
      XCTAssert(!LaunchMode.usesBrowserFlags(bundleID: id))
    }
    let browsers = browserIDs.compactMap {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
    }.compactMap(AppDiscoveryService.find)
    let generic = Client(app: URL(fileURLWithPath: "/Mock Client.app"), bundleID: nil)
    for app in [generic] + browsers {
      let profile = Profile(app)
      let browser = browserIDs.contains(app.bundleID ?? "")
      XCTAssert(profile.launchMode == .automatic)
      XCTAssert(profile.proxy(for: app, systemPort: 7897)?.chromium == browser)
      XCTAssert(LaunchMode.environment.usesChromium(for: app) == false)
      XCTAssert(LaunchMode.chromium.usesChromium(for: app))
    }
  }
}
