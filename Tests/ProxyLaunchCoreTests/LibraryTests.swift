import AppKit
import XCTest

@testable import ProxyLaunchCore

final class LibraryTests: XCTestCase {
  private let generic = Client(app: URL(fileURLWithPath: "/Mock Client.app"))
  private let prefs = UserDefaults(suiteName: "local.proxylaunch.tests.\(UUID().uuidString)")!
  override func tearDown() {
    prefs.removeObject(forKey: "library")
    super.tearDown()
  }
  func testSystemExceptionsAreNeverStored() throws {
    var library = Library()
    library.add([generic, generic])
    XCTAssert(library.profiles.count == 1 && library.selection == generic.id)
    let initial = library.profiles[0]
    XCTAssert(initial.proxy(systemPort: 7897)?.bypass == ProxyService.systemBypass)
    library.save(prefs)
    let encoded = String(decoding: try XCTUnwrap(prefs.data(forKey: "library")), as: UTF8.self)
    XCTAssert(!encoded.lowercased().contains("bypass"))
    var other = Library.load(prefs).profiles[0]
    for rules in ["first.test", "second.test", ""] {
      XCTAssert(initial.proxy(systemPort: 7897, systemBypass: rules)?.bypass == rules)
      XCTAssert(other.proxy(systemPort: 7897, systemBypass: rules)?.bypass == rules)
    }
    let empty = try XCTUnwrap(other.proxy(systemPort: 7897, systemBypass: ""))
    XCTAssert(empty.env["NO_PROXY"] == "" && empty.env["no_proxy"] == "")
    other.launchMode = .chromium
    let browser = try XCTUnwrap(
      other.proxy(systemPort: 7897, systemBypass: "*.example.test, <local>, ::1"))
    XCTAssert(browser.env["NO_PROXY"] == ".example.test,::1")
    XCTAssert(browser.appArguments.last == "--proxy-bypass-list=*.example.test;<local>;[::1]")
    let snapshot = (browser.appArguments + browser.env.map { $0.key + "=" + $0.value }).joined(
      separator: " ")
    XCTAssert(ProcessService(proxy: browser).classify(snapshot) == .matched)
  }

  func testPersistenceAndRemoval() throws {
    var library = Library()
    library.add([generic, generic])
    let initial = library.profiles[0]
    XCTAssert(library.profiles[0].proxy(systemPort: 7897)?.appArguments.isEmpty == true)
    for mode in [LaunchMode.environment, .chromium, .automatic] {
      library.profiles[0].launchMode = mode
      library.save(prefs)
      let restored = Library.load(prefs).profiles[0]
      XCTAssert(restored.launchMode == mode)
      XCTAssert(restored.proxy(systemPort: 7897)?.chromium == (mode == .chromium))
    }
    library.profiles[0].autoPort = false
    library.profiles[0].manualPort = "7890"
    library.profiles[0].launchMode = .chromium
    library.save(prefs)
    XCTAssert(Library.load(prefs) == library)
    let config = try XCTUnwrap(
      Library.load(prefs).profiles[0].proxy(
        systemPort: 8888, systemBypass: "system.test"))
    XCTAssertEqual(config.port, 7890)
    XCTAssertEqual(config.exceptions, ["system.test"])
    XCTAssertEqual(config.env["NO_PROXY"], "system.test")
    XCTAssertEqual(config.appArguments.last, "--proxy-bypass-list=system.test")
    let refreshed = try XCTUnwrap(
      Library.load(prefs).profiles[0].proxy(systemPort: nil, systemBypass: "new.test, new.test"))
    XCTAssertEqual(refreshed.port, 7890)
    XCTAssertEqual(refreshed.env["no_proxy"], "new.test")
    XCTAssertEqual(refreshed.appArguments.last, "--proxy-bypass-list=new.test")
    XCTAssert(
      initial.proxy(systemPort: 8888, systemBypass: "system.test")?.exceptions == ["system.test"])
    XCTAssert(config.appArguments.first == "--proxy-server=http://127.0.0.1:7890")
    library.remove(generic.id)
    library.save(prefs)
    XCTAssert(Library.load(prefs).profiles.isEmpty)
  }
}
