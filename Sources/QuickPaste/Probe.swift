import AppKit

func probe(_ mode: String) throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  let board = NSPasteboard.withUniqueName()
  defer {
    board.releaseGlobally()
    try? fm.removeItem(at: root)
  }
  let a = root.appendingPathComponent("甲.txt")
  let b = root.appendingPathComponent("乙.txt")
  for u in [a, b] { try Data("测试".utf8).write(to: u) }
  let img = NSImage(size: NSSize(width: 80, height: 40), flipped: false) { r in
    NSColor.systemIndigo.setFill()
    r.fill()
    return true
  }
  let text = "中文 AA123"
  let rich = NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.blue])
  let link = URL(string: "https://example.invalid/")!
  let initial = NSWorkspace.shared.frontmostApplication?.processIdentifier
  let cases: [(String, [NSPasteboardWriting])] = [
    ("text", [text as NSString]), ("RTF", [rich]), ("image", [img]), ("file", [a as NSURL]),
    ("files", [a as NSURL, b as NSURL]), ("folder", [root as NSURL]), ("link", [link as NSURL]),
  ]
  for (name, items) in cases {
    board.clearContents()
    precondition(board.writeObjects(items))
    let count = board.changeCount
    if name == "files" {
      precondition(board.readObjects(forClasses: [NSURL.self]) as? [URL] == [a, b])
    }
    if name == "RTF" { precondition(board.data(forType: .rtf) != nil) }
    if name == "text" { precondition(board.string(forType: .string) == text) }
    if name == "image" { precondition(NSImage(pasteboard: board) != nil) }
    let services = NSSharingService.sharingServices(forItems: items)
    print(
      name, count,
      services.map(\.title).filter {
        $0.lowercased().contains("localsend") || $0.contains("投送") || $0.contains("AirDrop")
      }, NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: items) == true)
  }
  print(
    "unchanged frontmost", initial == NSWorkspace.shared.frontmostApplication?.processIdentifier)
  let dest = URL(fileURLWithPath: ".build/check.bookmark")
  if mode == "--probe-save" {
    let url = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    try url.bookmarkData(options: .minimalBookmark).write(to: dest)
  } else if mode == "--probe-read" {
    defer { try? fm.removeItem(at: dest) }
    var stale = false
    let url = try URL(
      resolvingBookmarkData: Data(contentsOf: dest), options: [.withoutUI, .withoutMounting],
      bookmarkDataIsStale: &stale)
    print(
      "bookmark stale", stale, "read", fm.isReadableFile(atPath: url.path), "write access",
      fm.isWritableFile(atPath: url.path))
  }
}
