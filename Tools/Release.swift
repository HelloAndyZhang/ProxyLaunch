import CryptoKit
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

func archive(_ name: String, files: [String: URL], work: URL) throws -> String {
  let staging = work.appendingPathComponent(name)
  let check = work.appendingPathComponent(name + "-check")
  let zip = work.appendingPathComponent(name + ".zip")
  for (path, source) in files {
    let target = staging.appendingPathComponent(path)
    try fm.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.copyItem(at: source, to: target)
  }
  let entries = try fm.contentsOfDirectory(atPath: staging.path).sorted()
  try run(
    "tar",
    [
      "-c", "--format", "zip", "--options", "zip:hdrcharset=UTF-8", "--no-mac-metadata",
      "-f", zip.path, "-C", staging.path,
    ] + entries)
  try run("ditto", ["-x", "-k", zip.path, check.path])
  for (path, original) in files {
    let item = check.appendingPathComponent(path)
    if item.pathExtension == "app" {
      try verify(item)
    } else if !fm.contentsEqual(atPath: item.path, andPath: original.path) {
      throw ReleaseError("归档校验失败 \(path)")
    }
  }
  let data = try Data(contentsOf: zip)
  try data.write(to: dist.appendingPathComponent(zip.lastPathComponent), options: .atomic)
  let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  return "\(hash)  \(zip.lastPathComponent)\n"
}

func package(_ app: URL, in work: URL) throws {
  guard
    let version = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String
  else { throw ReleaseError("无法读取应用版本") }
  let name = "ProxyLaunch-\(version)"
  try fm.createDirectory(at: dist, withIntermediateDirectories: true)
  // Only include project sources and the explicitly listed resources.
  var sources = [String: URL]()
  for path in ["Package.swift", ".gitignore", "README.md", "Resources/Info.plist", "Docs/" + guide]
  {
    sources[path] = root.appendingPathComponent(path)
  }
  for folder in ["Sources", "Tests", "Tools"] {
    let dir = root.appendingPathComponent(folder)
    for path in try fm.subpathsOfDirectory(atPath: dir.path) where path.hasSuffix(".swift") {
      let file = dir.appendingPathComponent(path)
      guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
        continue
      }
      sources[folder + "/" + path] = file
    }
  }
  let binary = try archive(
    name + "-macOS-arm64",
    files: [app.lastPathComponent: app, guide: root.appendingPathComponent("Docs/" + guide)],
    work: work)
  let source = try archive(name + "-source", files: sources, work: work)
  try (binary + source).write(
    to: dist.appendingPathComponent(name + "-SHA256.txt"), atomically: true, encoding: .utf8)
  print(binary + source, terminator: "")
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
