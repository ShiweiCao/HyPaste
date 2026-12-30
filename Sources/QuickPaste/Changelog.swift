import Foundation

struct Changelog {
  struct Entry: Equatable {
    let title: String
    let detail: String
  }

  static let current: Changelog = {
    let bundle = Bundle.main
    let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    if version != nil || bundle.bundleURL.pathExtension == "app" {
      return Changelog(version: version, file: bundle.url(forResource: "CHANGELOG", withExtension: "md"))
    }

    // SwiftPM executables can read the checkout's version and notes without using the working directory.
    let project = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let info = try? Data(contentsOf: project.appendingPathComponent("Info.plist"))
    let plist = info.flatMap {
      (try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any]
    }
    return Changelog(
      version: plist?["CFBundleShortVersionString"] as? String,
      file: project.appendingPathComponent("CHANGELOG.md"))
  }()

  let version: String?
  let entries: [Entry]

  init(version: String?, file: URL?) {
    self.version = version
    if let version, let file, let text = try? String(contentsOf: file, encoding: .utf8) {
      entries = Self.parse(text, version: version)
    } else {
      entries = []
    }
  }

  private static func parse(_ text: String, version: String) -> [Entry] {
    let lines = text.split(whereSeparator: \.isNewline)
    guard lines.first == "# 轻贴 \(version)" else { return [] }
    var result: [Entry] = []
    for line in lines.dropFirst() {
      guard line.hasPrefix("- **"), let divider = line.range(of: "**　") else { return [] }
      let titleStart = line.index(line.startIndex, offsetBy: 4)
      guard divider.lowerBound > titleStart, divider.upperBound < line.endIndex else { return [] }
      let title = String(line[titleStart..<divider.lowerBound])
      let detail = String(line[divider.upperBound...])
      result.append(Entry(title: title, detail: detail))
    }
    return result
  }
}

func checkChangelog(_ root: URL) throws {
  let file = root.appendingPathComponent("CHANGELOG.md")
  let version = "1.2.3"
  let content = "# 轻贴 \(version)\r\n\r\n- **快捷键**　自定义组合键。\r\n- **搜索**　突出显示命中词。\r\n"
  try content.write(to: file, atomically: true, encoding: .utf8)
  try require(
    Changelog(version: version, file: file).entries == [
      .init(title: "快捷键", detail: "自定义组合键。"),
      .init(title: "搜索", detail: "突出显示命中词。"),
    ], "read changelog titles and details")
  try require(
    Changelog(version: "1.2.4", file: file).entries.isEmpty
      && Changelog(version: nil, file: file).entries.isEmpty
      && Changelog(version: version, file: nil).entries.isEmpty,
    "skip missing or mismatched changelog")
  try (content + "\r\n# 轻贴 1.2.2\r\n- **旧版本**　旧条目。").write(
    to: file, atomically: true, encoding: .utf8)
  try require(
    Changelog(version: version, file: file).entries.isEmpty, "skip changelogs with multiple versions")
  if Bundle.main.bundleURL.pathExtension == "app" {
    try require(!Changelog.current.entries.isEmpty, "bundled changelog matches the app version")
  }
  print("PASS current changelog / missing, mismatched and multiple versions")
}
