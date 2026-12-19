import Foundation

let fm = FileManager.default
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let build = root.appendingPathComponent("build")
let dist = root.appendingPathComponent("dist")
let guide = "使用说明.txt"

struct ReleaseError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

@discardableResult
func run(_ tool: String, _ arguments: [String]) throws -> String {
  let process = Process()
  process.currentDirectoryURL = root
  process.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  try process.run()
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  guard process.terminationStatus == 0 else {
    throw ReleaseError("\(tool) 失败，退出码 \(process.terminationStatus)\n\(output)")
  }
  return output
}

func verify(_ app: URL) throws {
  let binary = app.appendingPathComponent("Contents/MacOS/ProxyLaunch")
  guard fm.isExecutableFile(atPath: binary.path),
    try run("lipo", ["-archs", binary.path]) == "arm64"
  else { throw ReleaseError("应用需要可执行的 arm64 二进制文件") }
  try run("codesign", ["--verify", "--deep", "--strict", app.path])
}

func buildApp(in work: URL) throws -> URL {
  let flags = ["swift", "build", "-c", "release", "--arch", "arm64"]
  try run("xcrun", flags + ["--product", "ProxyLaunch"])
  let output = try run("xcrun", flags + ["--show-bin-path"])
  let bundle = work.appendingPathComponent("ProxyLaunch.app")
  let contents = bundle.appendingPathComponent("Contents")
  let binary = contents.appendingPathComponent("MacOS/ProxyLaunch")
  let resources = contents.appendingPathComponent("Resources")
  let icons = work.appendingPathComponent("Launcher.iconset")
  for dir in [binary.deletingLastPathComponent(), resources, icons] {
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  }
  try fm.copyItem(
    at: root.appendingPathComponent("Resources/Info.plist"),
    to: contents.appendingPathComponent("Info.plist"))
  try fm.copyItem(
    at: URL(fileURLWithPath: output).appendingPathComponent("ProxyLaunch"), to: binary)
  try run("xcrun", ["swift", "Tools/GenerateIcon.swift", icons.path])
  try run(
    "iconutil",
    ["-c", "icns", icons.path, "-o", resources.appendingPathComponent("Launcher.icns").path])
  try run("strip", ["-x", binary.path])
  try run("codesign", ["--force", "--sign", "-", "--options", "runtime", bundle.path])
  try verify(bundle)
  let app = build.appendingPathComponent(bundle.lastPathComponent)
  if fm.fileExists(atPath: app.path) {
    _ = try fm.replaceItemAt(app, withItemAt: bundle)
  } else {
    try fm.moveItem(at: bundle, to: app)
  }
  print("已构建 \(app.path)")
  return app
}

func package(_ app: URL, in work: URL) throws {
  guard
    let version = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String
  else { throw ReleaseError("无法读取应用版本") }

  // 仅将应用、安装快捷方式和使用说明放入镜像。
  let staging = work.appendingPathComponent("ProxyLaunch")
  try fm.createDirectory(at: staging, withIntermediateDirectories: true)
  try fm.copyItem(at: app, to: staging.appendingPathComponent(app.lastPathComponent))
  try fm.createSymbolicLink(
    atPath: staging.appendingPathComponent("Applications").path,
    withDestinationPath: "/Applications")
  try fm.copyItem(
    at: root.appendingPathComponent("Docs/" + guide), to: staging.appendingPathComponent(guide))

  // 在临时目录生成并校验压缩只读镜像，成功后再替换同版本的发布包。
  let image = work.appendingPathComponent("ProxyLaunch-\(version).dmg")
  try run(
    "hdiutil",
    [
      "create", "-volname", "ProxyLaunch", "-srcfolder", staging.path, "-fs", "HFS+",
      "-format", "UDZO", image.path,
    ])
  try run("hdiutil", ["verify", image.path])
  try fm.createDirectory(at: dist, withIntermediateDirectories: true)
  let output = dist.appendingPathComponent(image.lastPathComponent)
  if fm.fileExists(atPath: output.path) {
    _ = try fm.replaceItemAt(output, withItemAt: image)
  } else {
    try fm.moveItem(at: image, to: output)
  }
  print("已打包 \(output.path)")
}

func release() throws {
  let args = Array(CommandLine.arguments.dropFirst())
  guard args == ["build"] || args == ["package"] else {
    throw ReleaseError("用法 swift Tools/Release.swift build 或 swift Tools/Release.swift package")
  }
  let work = build.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: work, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: work) }
  let app = try buildApp(in: work)
  if args == ["package"] { try package(app, in: work) }
}

do {
  try release()
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
