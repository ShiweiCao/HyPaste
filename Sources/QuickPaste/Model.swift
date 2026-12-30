import AppKit
import CryptoKit

let fm = FileManager.default
let MiB = 1 << 20
struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ reason: String) { errorDescription = reason }
}
func uuid() -> String { UUID().uuidString }
func pack<T: Encodable>(_ item: T) throws -> Data {
  let encoder = PropertyListEncoder()
  encoder.outputFormat = .binary
  return try encoder.encode(item)
}
func unpack<T: Decodable>(_ bytes: Data) throws -> T {
  try PropertyListDecoder().decode(T.self, from: bytes)
}
func digest(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
func directory(_ url: URL) throws -> URL {
  try fm.createDirectory(
    at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  return url
}
func bookmark(_ data: Data) throws -> URL {
  var stale = false
  return try URL(
    resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
    bookmarkDataIsStale: &stale)
}

struct FileRef: Codable {
  let path: String
  let mark: Data?
  let identity: Data?
  let size: Int
  let folder: Bool
  let recordedSize: Bool?
  static func token(_ url: URL) -> Data? {
    guard
      let id = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    else { return nil }
    return try? NSKeyedArchiver.archivedData(withRootObject: id, requiringSecureCoding: false)
  }
  init(_ url: URL) {
    path = url.path
    mark = try? url.bookmarkData()
    identity = Self.token(url)
    let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
    size = info?.fileSize ?? 0
    folder = info?.isDirectory ?? false
    recordedSize = info?.fileSize != nil
  }
  func resolve() throws -> URL {
    let original = URL(fileURLWithPath: path)
    let url = mark.flatMap { try? bookmark($0) } ?? original
    if path.hasPrefix("/Volumes/"),
      !fm.fileExists(
        atPath: "/Volumes/" + String(path.split(separator: "/").dropFirst().first ?? ""))
    {
      throw Failure("外置卷未连接，请重新挂载")
    }
    if let identity, Self.token(url) != identity,
      let siblings = fm.enumerator(
        at: original.deletingLastPathComponent(),
        includingPropertiesForKeys: [.fileResourceIdentifierKey],
        options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants])
    {
      for case let candidate as URL in siblings.prefix(256)
      where Self.token(candidate) == identity && fm.isReadableFile(atPath: candidate.path) {
        return candidate
      }
    }
    guard fm.fileExists(atPath: url.path) else { throw Failure("文件已移动或不可用，请重新关联") }
    guard fm.isReadableFile(atPath: url.path) else { throw Failure("没有文件读取权限") }
    guard let identity, Self.token(url) == identity else { throw Failure("无法确认原文件身份，请重新关联") }
    return url
  }
}
enum Kind: String, Codable, CaseIterable {
  case text = "文本"
  case rich = "富文本"
  case color = "颜色"
  case code = "代码"
  case link = "链接"
  case image = "图片"
  case files = "文件"
}
struct Attachment: Codable {
  let name: String
  let data: Data
}
struct Payload: Codable {
  var text = ""
  var rtf: Data?
  var html: Data?
  var image: Data?
  var files: [FileRef] = []
  var copies: [Attachment] = []
  var kind: Kind {
    if !files.isEmpty || !copies.isEmpty { return .files }
    if image != nil { return .image }
    if Swatch(text) != nil { return .color }
    if text.count < 4096, let url = URL(string: text),
      ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil,
      !text.contains(where: \.isWhitespace)
    {
      return .link
    }
    if text.prefix(300).range(
      of: #"(^|\n)\s*(//|#!|func |import |let |const |def |class |var |<\w+>|SELECT |[\{\[]\s*")"#,
      options: .regularExpression) != nil
    {
      return .code
    }
    return rtf != nil || html != nil ? .rich : .text
  }
  var names: [String] {
    files.map { URL(fileURLWithPath: $0.path).lastPathComponent } + copies.map(\.name)
  }
  var body: String { names.isEmpty ? text : names.joined(separator: "\n") }
  func copied(limit: Int = 16 * MiB, progress: Progress? = nil) throws -> Payload {
    var remaining = limit
    var result = Payload()
    for file in files {
      let url = try file.resolve()
      guard !file.folder,
        try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
      else { throw Failure("仅支持普通文件") }
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      var bytes = Data()
      while bytes.count <= remaining {
        if progress?.isCancelled == true { throw Failure("已取消副本操作") }
        guard let block = try handle.read(upToCount: min(256 * 1024, remaining + 1 - bytes.count)),
          !block.isEmpty
        else { break }
        bytes.append(block)
        progress?.completedUnitCount += Int64(block.count)
      }
      guard bytes.count <= remaining else { throw Failure("文件组超过 16 MB") }
      remaining -= bytes.count
      result.copies.append(Attachment(name: url.lastPathComponent, data: bytes))
    }
    return result
  }
  func urls(in root: URL) throws -> [URL] {
    if !files.isEmpty { return try files.map { try $0.resolve() } }
    return try copies.enumerated().map { i, item in
      guard !item.name.isEmpty, item.name != ".", item.name != "..", !item.name.contains("/"),
        !item.name.contains("\0")
      else { throw Failure("副本文件名无效") }
      let dir = try directory(root.appendingPathComponent(uuid()))
      let file = dir.appendingPathComponent(item.name)
      try item.data.write(to: file, options: .withoutOverwriting)
      return file
    }
  }
}
struct EntryDetails: Codable, Equatable {
  var characters: Int?
  var lines: Int?
  var files: FileDetails?

  static func supports(_ kind: Kind) -> Bool {
    kind == .text || kind == .rich || kind == .code || kind == .files
  }
  static func make(_ payload: Payload, kind: Kind) -> Self? {
    if kind == .files { return Self(files: FileDetails(payload)) }
    return text(payload.text, kind: kind)
  }
  static func text(_ text: String, kind: Kind) -> Self? {
    guard supports(kind), kind != .files else { return nil }
    if kind == .code {
      var characters = 0
      var breaks = 0
      for character in text {
        characters += 1
        if character.isNewline { breaks += 1 }
      }
      let lines = breaks + (text.last?.isNewline == false ? 1 : 0)
      return Self(characters: characters, lines: lines)
    }
    return Self(characters: text.count)
  }
  var label: String? {
    guard let characters else { return nil }
    return lines.map { "\($0) 行 · \(characters) 字" } ?? "\(characters) 字"
  }
}
struct FileDetails: Codable, Equatable {
  let count: Int
  let folders: Int
  let type: String?
  let bytes: Int?

  init(_ payload: Payload) {
    count = payload.files.count + payload.copies.count
    folders = payload.files.filter(\.folder).count
    var types = Set<String>()
    var total: Int? = 0
    func add(_ name: String, _ size: Int?) {
      types.insert((name as NSString).pathExtension.lowercased())
      if let size, size >= 0, let value = total {
        let sum = value.addingReportingOverflow(size)
        total = sum.overflow ? nil : sum.partialValue
      } else {
        total = nil
      }
    }
    for ref in payload.files where !ref.folder {
      add(ref.path, (ref.recordedSize ?? (ref.size > 0)) ? ref.size : nil)
    }
    for copy in payload.copies { add(copy.name, copy.data.count) }
    let extensionName = types.count == 1 ? types.first : nil
    type = extensionName.flatMap { (1...10).contains($0.count) ? $0.uppercased() : nil }
    bytes = count == folders ? nil : total
  }

  var label: String {
    let files = count - folders
    if folders == count { return "\(folders) 个文件夹" }
    if folders > 0 { return "\(files) 个文件 · \(folders) 个文件夹" }
    return [type, "\(files) 个文件"].compactMap { $0 }.joined(separator: " · ")
  }
  var sizeLabel: String? {
    bytes.map { value in
      let size = ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
      return folders > 0 ? "文件 \(size)" : size
    }
  }
}

enum EntrySource {
  static let remote = "来自其他设备"
  static let unknown = "未知来源"
  static let loginWindow = "loginwindow"
  static let loginWindowBundle = "com.apple.loginwindow"

  static func isLoginWindow(_ value: String) -> Bool {
    let value = value.lowercased()
    return value == loginWindow || value == loginWindowBundle
  }
}

struct Entry: Codable, Identifiable, Equatable {
  static let previewLimit = 640
  var id = uuid()
  var hash = ""
  var kind: Kind = .text
  var preview = ""
  var source = "轻贴"
  var bundle = ""
  var time = Date()
  var device = ""
  var machine = ""
  var seq = 0
  var title = ""
  var note = ""
  var tags: [String] = []
  var star = false
  var locked = false
  var saved = false
  var format = "原始"
  var rank = 0.0
  var version = 0
  var author = ""
  var shared = false
  var details: EntryDetails?
  var isRemoteClipboard: Bool { source == EntrySource.remote && bundle.isEmpty }
  var displaySource: String {
    EntrySource.isLoginWindow(source) || EntrySource.isLoginWindow(bundle)
      ? EntrySource.unknown : source
  }
  var sourceBundle: String? {
    guard !bundle.isEmpty, !EntrySource.isLoginWindow(bundle), !EntrySource.isLoginWindow(source)
    else { return nil }
    return bundle
  }
  var output: String { Swatch(preview)?.output(format) ?? preview }
  var caption: String { title.isEmpty ? (preview.isEmpty ? kind.rawValue : output) : title }

  var isShortToken: Bool {
    guard kind == .text else { return false }
    let bytes = preview.utf8.prefix(19)
    guard (2...18).contains(bytes.count), bytes.first != 45, bytes.last != 45 else { return false }
    var digit = false
    var separator = false
    for byte in bytes {
      switch byte {
      case 48...57: digit = true
      case 65...90: break
      case 45 where !separator: break
      default: return false
      }
      separator = byte == 45
    }
    return digit
  }

  func relativeTime(now: Date = Date(), calendar: Calendar = .current) -> String {
    let today = calendar.startOfDay(for: now)
    if time >= today {
      let seconds = max(0, Int(now.timeIntervalSince(time)))
      if seconds < 60 { return "刚刚" }
      if seconds < 3600 { return "\(seconds / 60) 分钟前" }
      return "\(seconds / 3600) 小时前"
    }
    let day = calendar.startOfDay(for: time)
    if let days = calendar.dateComponents([.day], from: day, to: today).day, days == 1 || days == 2 {
      let clock = calendar.dateComponents([.hour, .minute], from: time)
      let prefix = days == 1 ? "昨天" : "前天"
      return prefix + String(format: " %02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
    }
    return time.formatted(date: .numeric, time: .omitted)
  }
}
struct Filter: Equatable {
  enum Facet { case kind, source, device, day, manual }
  var query = "", tag = "", source = "", device = ""
  var kind: Kind?
  var day: Date?
  var favorites = false, privateOnly = false
  var manual = false

  var hasFacets: Bool { kind != nil || !source.isEmpty || !device.isEmpty || day != nil || manual }

  mutating func remove(_ facet: Facet) {
    switch facet {
    case .kind: kind = nil
    case .source: source = ""
    case .device: device = ""
    case .day: day = nil
    case .manual: manual = false
    }
  }
}
enum SearchMatch {
  static func range(
    in text: String, query: String, within bounds: Range<String.Index>? = nil
  ) -> Range<String.Index>? {
    guard !query.isEmpty else { return nil }
    guard let match = text.range(of: query, options: .caseInsensitive, range: bounds),
      !match.isEmpty
    else { return nil }
    return match
  }
  static func excerpt(in text: String, around match: Range<String.Index>) -> String {
    let context = text[..<match.lowerBound].suffix(10)
    let start = context.lastIndex(where: \.isNewline).map { text.index(after: $0) }
      ?? context.startIndex
    let end = text.index(match.upperBound, offsetBy: 128, limitedBy: text.endIndex) ?? text.endIndex
    return (start == text.startIndex ? "" : "…") + String(text[start..<end])
      + (end == text.endIndex ? "" : "…")
  }
}
struct Swatch {
  let original: String
  var r = 0.0, g = 0.0, b = 0.0, a = 1.0
  static let modes = ["原始", "HEX", "RGB", "RGBA", "HSL"]
  init?(_ raw: String) {
    guard raw.utf8.count <= 128 else { return nil }
    original = raw
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s.hasPrefix("#") || (s.count == 6 && s.contains(where: \.isLetter)) {
      var h = String(s.dropFirst(s.hasPrefix("#") ? 1 : 0))
      guard [3, 4, 6, 8].contains(h.count), h.allSatisfy(\.isHexDigit) else { return nil }
      if h.count <= 4 { h = h.map { String(repeating: $0, count: 2) }.joined() }
      if h.count == 6 { h += "ff" }
      guard let v = UInt32(h, radix: 16) else { return nil }
      r = Double(v >> 24) / 255
      g = Double(v >> 16 & 255) / 255
      b = Double(v >> 8 & 255) / 255
      a = Double(v & 255) / 255
      return
    }
    guard let start = s.firstIndex(of: "("), s.last == ")" else { return nil }
    let fn = String(s[..<start])
    guard ["rgb", "rgba", "hsl", "hsla"].contains(fn) else { return nil }
    let parts = s[s.index(after: start)...].dropLast().components(separatedBy: ",").map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard parts.count == (fn.hasSuffix("a") ? 4 : 3) else { return nil }
    func value(_ i: Int, _ full: Double) -> Double? {
      let v = parts[i]
      let percent = v.hasSuffix("%")
      guard let n = Double(percent ? String(v.dropLast()) : v), n >= 0, n <= (percent ? 100 : full)
      else { return nil }
      return n / (percent ? 100 : full)
    }
    if parts.count == 4 {
      guard let alpha = value(3, 1) else { return nil }
      a = alpha
    }
    if fn.hasPrefix("rgb") {
      guard let x = value(0, 255), let y = value(1, 255), let z = value(2, 255) else { return nil }
      r = x
      g = y
      b = z
    } else {
      guard let hue = Double(parts[0]), hue.isFinite, parts[1].hasSuffix("%"),
        parts[2].hasSuffix("%"), let sat = value(1, 1), let light = value(2, 1)
      else { return nil }
      let h = (hue.truncatingRemainder(dividingBy: 360) + 360) / 30
      func channel(_ n: Double) -> Double {
        let k = (n + h).truncatingRemainder(dividingBy: 12)
        return light - sat * min(light, 1 - light) * max(-1, min(k - 3, 9 - k, 1))
      }
      r = channel(0)
      g = channel(8)
      b = channel(4)
    }
  }
  var dark: Bool {
    func linear(_ c: Double) -> Double { pow((c * a + 1 - a + 0.055) / 1.055, 2.4) }
    return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) < 0.18
  }
  func output(_ mode: String) -> String {
    let v = [r, g, b].map { Int(($0 * 255).rounded()) }
    func number(_ x: Double) -> String { String(format: "%.6g", x) }
    let rgb = v.map(String.init).joined(separator: ", ")
    switch mode {
    case "HEX":
      return "#"
        + (v + (a < 1 ? [Int((a * 255).rounded())] : [])).map { String(format: "%02X", $0) }
        .joined()
    case "RGB" where a == 1: return "rgb(\(rgb))"
    case "RGB", "RGBA": return "rgba(\(rgb), \(number(a)))"
    case "HSL":
      let high = max(r, g, b)
      let low = min(r, g, b)
      let delta = high - low
      let l = (high + low) / 2
      let s = delta == 0 ? 0 : delta / (1 - abs(2 * l - 1))
      let h =
        delta == 0
        ? 0 : (high == r ? (g - b) / delta : high == g ? (b - r) / delta + 2 : (r - g) / delta + 4)
      let args =
        "\(number((h*60+360).truncatingRemainder(dividingBy:360))), \(number(s*100))%, \(number(l*100))%"
      return a == 1 ? "hsl(\(args))" : "hsla(\(args), \(number(a)))"
    default: return original
    }
  }
}
