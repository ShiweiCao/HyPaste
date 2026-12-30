import SwiftUI

struct CustomTag {
  let name: String
  let locked: Bool

  static func validatedName(_ input: String) throws -> String {
    let name = input.trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty,
      !name.contains(where: { $0.isNewline || $0 == "," || $0 == "，" || $0 == "\0" })
    else { throw Failure("标签名称不能为空，也不能包含换行或逗号") }
    return name
  }
}

enum TagColor: String, CaseIterable {
  case purple, teal, orange, pink, blue, green

  static func automatic(_ name: String) -> TagColor {
    allCases[name.utf8.reduce(0) { $0 + Int($1) } % allCases.count]
  }
  var title: String {
    switch self {
    case .purple: "紫色"
    case .teal: "青色"
    case .orange: "橙色"
    case .pink: "粉色"
    case .blue: "蓝色"
    case .green: "绿色"
    }
  }
  var color: NSColor {
    switch self {
    case .purple: .systemPurple
    case .teal: .systemTeal
    case .orange: .systemOrange
    case .pink: .systemPink
    case .blue: .systemBlue
    case .green: .systemGreen
    }
  }
  var swatch: NSImage {
    NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
      color.setFill()
      NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
      return true
    }
  }
}

// The main thread can revoke queued private writes without waiting for their batch.
final class PrivateTagAccess: @unchecked Sendable {
  private let lock = NSLock()
  private var revoked = false

  func revoke() { lock.withLock { revoked = true } }

  func withAccess<T>(until deadline: TimeInterval, _ action: () throws -> T) throws -> T {
    try lock.withLock {
      guard !revoked, ProcessInfo.processInfo.systemUptime < deadline else {
        throw Failure("私密分组已上锁")
      }
      return try action()
    }
  }
}

struct TagPermit {
  var access: PrivateTagAccess?
  var deadline: TimeInterval = .infinity

  func check() throws { try withAccess {} }

  func withAccess<T>(_ action: () throws -> T) throws -> T {
    guard let access else { return try action() }
    return try access.withAccess(until: deadline, action)
  }
}

private final class TagMenuItem: NSMenuItem {
  let handler: () -> Void

  init(_ title: String, handler: @escaping () -> Void) {
    self.handler = handler
    super.init(title: title, action: #selector(invoke), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError() }
  @objc private func invoke() { handler() }
}

extension Controller {
  func tagMenu(for tag: CustomTag) -> NSMenu? {
    guard canManageTag(tag) else { return nil }
    let menu = NSMenu()
    let submenu = NSMenu()
    let selected = tagColors[tag.name]
    let automatic = TagMenuItem("自动配色") { [weak self] in self?.setTagColor(nil, for: tag) }
    automatic.state = selected == nil ? .on : .off
    submenu.addItem(automatic)
    submenu.addItem(.separator())
    for color in TagColor.allCases {
      let item = TagMenuItem(color.title) { [weak self] in self?.setTagColor(color, for: tag) }
      item.image = color.swatch
      item.state = selected == color ? .on : .off
      submenu.addItem(item)
    }
    let palette = NSMenuItem(title: "标签颜色", action: nil, keyEquivalent: "")
    palette.submenu = submenu
    menu.addItem(palette)
    menu.addItem(.separator())
    menu.addItem(TagMenuItem("重命名…") { [weak self] in self?.renameTag(tag) })
    menu.addItem(TagMenuItem("删除标签…") { [weak self] in self?.deleteTag(tag) })
    return menu
  }

  private func setTagColor(_ color: TagColor?, for tag: CustomTag) {
    guard let permit = permitTag(tag) else { return }
    perform {
      try self.db.setTagColor(color, for: tag, permit: permit)
      DispatchQueue.main.async {
        guard self.canManageTag(tag), (try? permit.check()) != nil else { return }
        self.tagColors[tag.name] = color
      }
    }
  }

  private func renameTag(_ tag: CustomTag) {
    guard let permit = permitTag(tag) else { return }
    let field = NSTextField(string: tag.name)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    guard ask("重命名标签", view: field, ok: "重命名"), (try? permit.check()) != nil else { return }
    changeTag(tag, to: field.stringValue, permit: permit)
  }

  private func deleteTag(_ tag: CustomTag) {
    guard let permit = permitTag(tag),
      ask("删除标签「\(tag.name)」？", "将从本分组的关联记录移除此标签，保留记录及其他标签。", ok: "删除"),
      (try? permit.check()) != nil
    else { return }
    changeTag(tag, to: nil, permit: permit)
  }

  private func changeTag(_ tag: CustomTag, to name: String?, permit: TagPermit) {
    perform {
      let result = try self.db.changeTag(tag, to: name, permit: permit)
      guard !result.entries.isEmpty else { return }
      DispatchQueue.main.async {
        if !tag.locked { self.scheduleSync() }
        self.finishTagChange(tag, to: result.name, entries: result.entries, permit: permit)
      }
    }
  }

  private func finishTagChange(
    _ tag: CustomTag, to name: String?, entries: [String: Entry], permit: TagPermit
  ) {
    queue = queue.map { entries[$0.id] ?? $0 }
    done = done.map { entries[$0.id] ?? $0 }
    guard panel.isVisible, filter.privateOnly == tag.locked, (try? permit.check()) != nil else { return }
    if filter.tag == tag.name { filter.tag = name ?? "" }
    if let current = anchor, let updated = entries[current.id] { anchor = updated }
    if let current = preview, let updated = entries[current.id] { preview = updated }
    if var point = back, point.filter.privateOnly == tag.locked {
      point.needsReload = point.needsReload || !point.filter.query.isEmpty
      if point.filter.tag == tag.name {
        point.filter.tag = name ?? ""
        if name == nil { point.needsReload = true }
      }
      point.items = point.items.map { entries[$0.id] ?? $0 }
      back = point
    }
    items = items.map { entries[$0.id] ?? $0 }
    reload(reset: false)
  }
}

extension Store {
  func setTagColor(_ color: TagColor?, for tag: CustomTag, permit: TagPermit = TagPermit()) throws {
    let scope = tag.locked ? 1 : 0
    try transaction(permittedBy: permit) {
      try permit.check()
      guard try count(
        "SELECT 1 FROM tags JOIN events ON events.id=tags.event WHERE tags.tag=? AND events.locked=? LIMIT 1",
        [tag.name, scope]) == 1
      else { throw Failure("标签已变更，请刷新后重试") }
      if let color {
        try run("INSERT OR REPLACE INTO tagColors VALUES(?,?,?)", [scope, tag.name, color.rawValue])
      } else {
        try run("DELETE FROM tagColors WHERE locked=? AND tag=?", [scope, tag.name])
      }
    }
  }

  func changeTag(
    _ tag: CustomTag, to input: String?, permit: TagPermit = TagPermit()
  ) throws -> (name: String?, entries: [String: Entry]) {
    let replacement = try input.map(CustomTag.validatedName)
    if let replacement, replacement.utf8.elementsEqual(tag.name.utf8) { return (replacement, [:]) }
    let scope = tag.locked ? 1 : 0
    return try transaction(permittedBy: permit) {
      try permit.check()
      if let replacement {
        let names = try rows(
          "SELECT DISTINCT tags.tag FROM tags JOIN events ON events.id=tags.event WHERE events.locked=?",
          [scope]) { $0.string() }
        guard !names.contains(where: {
          !$0.utf8.elementsEqual(tag.name.utf8)
            && $0.compare(replacement, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }) else { throw Failure("此分组已存在同名标签") }
      }
      let ids = try rows(
        "SELECT events.id FROM tags JOIN events ON events.id=tags.event WHERE tags.tag=? AND events.locked=?",
        [tag.name, scope]) { $0.string() }
      guard !ids.isEmpty else { throw Failure("标签已变更，请刷新后重试") }
      var entries: [String: Entry] = [:]
      for id in ids {
        try permit.check()
        let record = try rows("SELECT info,body FROM events WHERE id=?", [id]) {
          (try unpack($0.data()) as Entry, $0.fullText(1))
        }.first
        guard var (entry, body) = record else { throw Failure("记录已移除") }
        let originalSuffix = tagSuffix(entry.tags)
        guard !originalSuffix.isEmpty, body.hasSuffix(originalSuffix) else {
          throw Failure("标签索引已变更，请刷新后重试")
        }
        entry.tags = entry.tags.compactMap {
          $0.utf8.elementsEqual(tag.name.utf8) ? replacement : $0
        }
        body = String(body.dropLast(originalSuffix.count)) + tagSuffix(entry.tags)
        try exec("UPDATE state SET clock=clock+1")
        entry.version = try count("SELECT clock FROM state")
        entry.author = device
        try run("UPDATE events SET info=?,body=? WHERE id=?", [try pack(entry), body, id])
        try run("DELETE FROM tags WHERE event=? AND tag=?", [id, tag.name])
        if let replacement { try run("INSERT INTO tags VALUES(?,?)", [id, replacement]) }
        if enabled && entry.shared && !entry.locked && (entry.kind != .image || images)
          && (entry.kind != .files || entry.saved)
        {
          // The existing sync envelope carries a payload for shared records.
          let payload = try self.payload(entry)
          if payload.files.isEmpty && (images || payload.image == nil) {
            try enqueue(Change(id: id, entry: entry, payload: payload))
          }
        }
        entries[id] = entry
      }
      if let replacement {
        try run("DELETE FROM tagColors WHERE locked=? AND tag=?", [scope, replacement])
        try run("UPDATE tagColors SET tag=? WHERE locked=? AND tag=?", [replacement, scope, tag.name])
      } else {
        try run("DELETE FROM tagColors WHERE locked=? AND tag=?", [scope, tag.name])
      }
      return (replacement, entries)
    }
  }

  private func tagSuffix(_ tags: [String]) -> String {
    tags.map { "\n" + $0 }.joined().lowercased()
  }
}
