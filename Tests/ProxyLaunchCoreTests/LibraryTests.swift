import AppKit
import XCTest

@testable import ProxyLaunchCore

final class LibraryTests: XCTestCase {
  private let generic = Client(app: Bundle.main.bundleURL, bundleID: nil)
  private let suite = "local.proxylaunch.tests.\(UUID().uuidString)"
  private lazy var prefs = UserDefaults(suiteName: suite)!
  override func tearDown() {
    prefs.removePersistentDomain(forName: suite)
    super.tearDown()
  }

  func testLoadingMissingOrInvalidLibraryLeavesPreferencesUnchanged() {
    XCTAssertEqual(Library.load(prefs), Library())
    let original = Data("invalid".utf8)
    prefs.set(original, forKey: "library")
    XCTAssertEqual(Library.load(prefs), Library())
    XCTAssertEqual(prefs.data(forKey: "library"), original)
    XCTAssertNil(prefs.object(forKey: "library.unreadable"))

    let existing = Data("existing".utf8)
    prefs.set(existing, forKey: "library.unreadable")
    XCTAssertEqual(Library.load(prefs), Library())
    XCTAssertEqual(prefs.data(forKey: "library.unreadable"), existing)
  }

  func testSystemExceptionsAreNeverStored() throws {
    var library = Library()
    library.add([generic, generic])
    XCTAssert(library.profiles.count == 1 && library.selection == generic.id)
    let initial = library.profiles[0]
    XCTAssertEqual(initial.proxy(for: generic, systemPort: 7897)?.env, Proxy(port: 7897).env)
    library.save(prefs)
    let encoded = String(decoding: try XCTUnwrap(prefs.data(forKey: "library")), as: UTF8.self)
    XCTAssert(!encoded.lowercased().contains("bypass"))
    var other = Library.load(prefs).profiles[0]
    for rules in ["first.test", "second.test", ""] {
      let env = other.proxy(for: generic, systemPort: 7897, systemBypass: rules)?.env
      XCTAssertEqual(env, initial.proxy(for: generic, systemPort: 7897, systemBypass: rules)?.env)
      XCTAssert(env?["NO_PROXY"] == rules && env?["no_proxy"] == rules)
    }
    other.launchMode = .chromium
    let browser = try XCTUnwrap(
      other.proxy(for: generic, systemPort: 7897, systemBypass: "*.example.test, <local>, ::1, [::1]"))
    XCTAssert(browser.env["NO_PROXY"] == ".example.test,::1,[::1]")
    XCTAssert(browser.appArguments.last == "--proxy-bypass-list=*.example.test;<local>;[::1]")
    let snapshot = (browser.appArguments + browser.env.map { $0.key + "=" + $0.value }).joined(
      separator: " ")
    XCTAssert(ProcessService(proxy: browser).classify(snapshot) == .matched)
  }

  func testPersistenceAndRemoval() throws {
    var library = Library()
    library.add([generic, generic])
    XCTAssert(library.selected?.proxy(for: generic, systemPort: 7897)?.appArguments.isEmpty == true)
    for mode in [LaunchMode.environment, .chromium, .automatic] {
      library.profiles[0].launchMode = mode
      library.save(prefs)
      let restored = Library.load(prefs).profiles[0]
      XCTAssert(restored.launchMode == mode)
      XCTAssert(restored.proxy(for: generic, systemPort: 7897)?.chromium == (mode == .chromium))
    }
    library.profiles[0].autoPort = false
    library.profiles[0].manualPort = "7890"
    library.profiles[0].launchMode = .chromium
    XCTAssertFalse(library.profiles[0].cuaProxy)
    library.profiles[0].cuaProxy = true
    library.save(prefs)
    XCTAssert(Library.load(prefs) == library)
    let saved = try XCTUnwrap(Library.load(prefs).selected)
    let config = try XCTUnwrap(saved.proxy(for: generic, systemPort: 8888, systemBypass: "system.test"))
    XCTAssertFalse(config.cuaProxy)
    XCTAssertEqual(config.port, 7890)
    XCTAssertEqual(config.env["NO_PROXY"], "system.test")
    XCTAssertEqual(config.appArguments.last, "--proxy-bypass-list=system.test")
    let refreshed = try XCTUnwrap(
      saved.proxy(for: generic, systemPort: nil, systemBypass: "new.test, new.test"))
    XCTAssertEqual(refreshed.port, 7890)
    XCTAssertEqual(refreshed.env["no_proxy"], "new.test")
    XCTAssertEqual(refreshed.appArguments.last, "--proxy-bypass-list=new.test")
    XCTAssert(config.appArguments.first == "--proxy-server=http://127.0.0.1:7890")
    library.remove(generic.id)
    library.save(prefs)
    XCTAssert(Library.load(prefs).profiles.isEmpty)
  }
}
