import AppKit
import UniformTypeIdentifiers

final class Share: NSObject, NSSharingServiceDelegate, NSSharingServicePickerDelegate {
  weak var m: Controller?
  var folder: URL?
  var service: NSSharingService?
  var picker: NSSharingServicePicker?
  func end() {
    if let folder { try? fm.removeItem(at: folder) }
    m?.sender = nil
  }
  func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { end() }
  func sharingService(
    _ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error
  ) { end() }
  func sharingServicePicker(
    _ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?
  ) { if service == nil { end() } }
  func sharingServicePicker(
    _ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService
  ) -> NSSharingServiceDelegate? { self }
}
extension Controller {
  func modal<T>(_ action: () -> T) -> T {
    dialog = true
    defer {
      dialog = false
      if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
    }
    return action()
  }
  func ask(_ title: String, _ detail: String = "", view: NSView? = nil, ok: String = "确定") -> Bool {
    modal {
      let alert = NSAlert()
      alert.messageText = title
      alert.informativeText = detail
      alert.accessoryView = view
      if let view { alert.window.initialFirstResponder = view }
      alert.addButton(withTitle: ok)
      alert.addButton(withTitle: "取消")
      return alert.runModal() == .alertFirstButtonReturn
    }
  }
  func share(_ e: Entry, air: Bool) {
    guard sender == nil else {
      hint = "请先完成上一次分享"
      return
    }
    read(e) { p in
      let session = Share()
      session.m = self
      let items: [Any]
      if e.kind == .files {
        session.folder = try directory(self.temp.appendingPathComponent(uuid()))
        items = try p.urls(in: session.folder!)
      } else if let data = p.image, let img = NSImage(data: data) {
        items = [img]
      } else if e.kind == .link, let url = URL(string: p.text) {
        items = [url]
      } else {
        let text = e.kind == .color ? e.output : p.text
        if air {
          let folder = try directory(self.temp.appendingPathComponent(uuid()))
          session.folder = folder
          let url = folder.appendingPathComponent("轻贴.txt")
          try Data(text.utf8).write(to: url, options: .atomic)
          items = [url]
        } else {
          items = [text]
        }
      }
      self.sender = session
      let service =
        air
        ? NSSharingService(named: .sendViaAirDrop)
        : NSSharingService.sharingServices(forItems: items).first {
          $0.title.lowercased().contains("localsend")
        }
      if let service, service.canPerform(withItems: items) {
        session.service = service
        service.delegate = session
        service.perform(withItems: items)
      } else {
        self.hint = (air ? "隔空投送" : "LocalSend") + " 不可用，请检查系统分享扩展"
        let picker = NSSharingServicePicker(items: items)
        session.picker = picker
        picker.delegate = session
        if let view = self.panel.contentView {
          picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        } else {
          session.end()
        }
      }
    }
  }
  func dateFilter() {
    let date = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
    date.datePickerElements = .yearMonthDay
    date.dateValue = filter.day ?? Date()
    if ask("选择复制日期", view: date) {
      filter.day = date.dateValue
      reload()
    }
  }
  func newText(_ e: Entry? = nil, paste: Bool = false) {
    let locked = e?.locked ?? filter.privateOnly
    func editor(_ value: String) {
      let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 170))
      field.isRichText = false
      field.string = value
      field.font = .systemFont(ofSize: 15)
      field.allowsUndo = true
      let scroll = NSScrollView(frame: field.frame)
      scroll.documentView = field
      scroll.hasVerticalScroller = true
      guard ask(paste ? "编辑后粘贴" : "新建文本", "原记录保持不变。", view: scroll), !field.string.isEmpty else {
        return
      }
      let p = Payload(text: field.string)
      perform {
        let added = try self.db.save(p, info: Entry(locked: locked))
        DispatchQueue.main.async {
          self.changed()
          if paste { self.paste([added]) }
        }
      }
    }
    if let e { read(e) { editor($0.text) } } else { editor("") }
  }
  func annotate(_ e: Entry) {
    guard canAccess(e) else { return }
    let fields = [e.title, e.note, e.tags.joined(separator: "，")].enumerated().map { i, t in
      let f = NSTextField(frame: NSRect(x: 0, y: CGFloat(2 - i) * 36, width: 360, height: 27))
      f.stringValue = t
      f.placeholderString = ["标题", "备注", "标签，用逗号分隔"][i]
      return f
    }
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 105))
    fields.forEach { box.addSubview($0) }
    guard ask("整理记录", view: box) else { return }
    let title = fields[0].stringValue
    let note = fields[1].stringValue
    let tags = fields[2].stringValue.split(whereSeparator: { $0 == "，" || $0 == "," }).map {
      $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
    update(e) {
      $0.title = title
      $0.note = note
      $0.tags = Array(Set(tags)).sorted()
    }
  }
  func lock(_ e: Entry) {
    guard ask("移入私密分组？", "使用系统身份验证隐藏此记录。本地数据库未额外加密，其他重复记录仍保留在原分组。") else { return }
    queue.removeAll { $0.id == e.id }
    done.removeAll { $0.id == e.id }
    bindQueue()
    back = nil
    anchor = nil
    if e.kind == .link { links.cancel(e.id, model: self) }
    update(e) { $0.locked = true }
  }
  func exclude(_ id: String) {
    guard !id.isEmpty, !EntrySource.isLoginWindow(id) else { return }
    setExcluded(clip.excluded.union([id]))
    hint = "已排除来源应用"
  }
  func setExcluded(_ ids: Set<String>) {
    guard ids != clip.excluded else { return }
    prefs.set(ids.sorted().joined(separator: ", "), forKey: "excluded")
    clip.excluded = ids
    objectWillChange.send()
  }
  func uploadSelected() {
    let rows = chosen.filter {
      !$0.locked && !$0.shared && $0.kind != .files
        && ($0.kind != .image || prefs.bool(forKey: "images"))
    }
    guard !rows.isEmpty else {
      hint = "没有可补传的普通记录"
      return
    }
    guard ask("补传所选的 \(rows.count) 条记录？", "只补传选中的非私密、非文件记录。", ok: "补传") else { return }
    perform {
      for row in rows {
        guard self.prefs.bool(forKey: "cloud") && self.db.enabled else { throw Failure("已停止补传") }
        try self.db.save(self.db.payload(row), info: row, edit: true, sendFile: true)
      }
      DispatchQueue.main.async {
        self.changed()
        self.hint = "已加入同步队列"
      }
    }
  }
  func files(_ e: Entry, _ mode: String) {
    if mode == "sync" && e.locked {
      hint = "私密分组不能同步"
      return
    }
    if mode == "sync" && !cloud {
      hint = "请先在本机开启 iCloud 同步"
      return
    }
    read(e) { p in
      if mode == "copy" || mode == "sync" {
        let size = p.files.map(\.size).reduce(0, +) + p.copies.map { $0.data.count }.reduce(0, +)
        if mode == "sync"
          && !self.ask(
            "同步独立文件副本？",
            "约 \(ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file))，上限 16 MB。仅同步保存时的版本。",
            ok: "同步")
        {
          return
        }
        guard self.fileProgress == nil else {
          self.hint = "请先完成上一个副本"
          return
        }
        let progress = Progress(totalUnitCount: Int64(max(1, size)))
        self.fileProgress = progress
        self.hint = "正在保存副本…"
        self.perform {
          defer { DispatchQueue.main.async { self.fileProgress = nil } }
          let copy = try p.copies.isEmpty ? p.copied(progress: progress) : p
          guard !progress.isCancelled else { throw Failure("已取消副本操作") }
          guard mode != "sync" || (self.prefs.bool(forKey: "cloud") && self.db.enabled) else {
            throw Failure("同步已关闭")
          }
          try self.db.save(copy, info: Entry(locked: e.locked), sendFile: mode == "sync")
          DispatchQueue.main.async {
            self.hint = mode == "sync" ? "已加入同步队列" : "已保存副本"
            self.changed()
          }
        }
        return
      }
      let urls = try p.urls(in: self.temp)
      switch mode {
      case "show": NSWorkspace.shared.activateFileViewerSelecting(urls)
      case "open": for u in urls { NSWorkspace.shared.open(u) }
      default:
        let info = try urls.map { u in
          let size = try u.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
          return u.path + "\n"
            + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }
        _ = self.ask("文件简介", info.joined(separator: "\n\n"))
      }
    }
  }
  func relink(_ e: Entry) {
    let picker = NSOpenPanel()
    picker.canChooseDirectories = true
    picker.allowsMultipleSelection = true
    if modal({ picker.runModal() }) == .OK {
      let urls = picker.urls
      perform {
        try self.db.save(Payload(files: urls.map { FileRef($0) }), info: e, edit: true)
        DispatchQueue.main.async { self.changed() }
      }
    }
  }
  func transform(_ e: Entry, _ mode: String) {
    read(e) { p in
      guard let data = p.image, let image = NSImage(data: data),
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { throw Failure("图片格式不可用") }
      let width = mode == "rotate" ? cg.height : cg.width
      let height = mode == "rotate" ? cg.width : cg.height
      guard
        let ctx = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw Failure("图片尺寸过大") }
      if mode == "rotate" {
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.rotate(by: -CGFloat.pi / 2)
      }
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
      guard let result = ctx.makeImage() else { return }
      let rep = NSBitmapImageRep(cgImage: result)
      if mode == "save" {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "轻贴.png"
        if self.modal({ panel.runModal() }) == .OK, let url = panel.url {
          try rep.representation(using: .png, properties: [:])?.write(to: url, options: .atomic)
        }
      } else if let bytes = rep.representation(
        using: mode == "compress" ? .jpeg : .png, properties: [.compressionFactor: 0.7])
      {
        self.add(Payload(image: bytes), locked: e.locked)
      }
    }
  }
  func dragProvider(_ e: Entry) -> NSItemProvider {
    guard canAccess(e) else { return NSItemProvider() }
    drag = e
    let provider = NSItemProvider()
    if e.kind == .files {
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.fileURL.identifier, visibility: .all
      ) { handler in
        self.io.async {
          do {
            let u = try self.db.payload(e).urls(in: self.temp).first
            handler(u?.dataRepresentation, nil)
          } catch { handler(nil, error) }
        }
        return nil
      }
    }
    provider.registerDataRepresentation(
      forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all
    ) { handler in
      self.io.async {
        do {
          let p = try self.db.payload(e)
          handler(Data((e.kind == .color ? e.output : p.body).utf8), nil)
        } catch { handler(nil, error) }
      }
      return nil
    }
    if e.kind == .image {
      provider.registerDataRepresentation(
        forTypeIdentifier: UTType.image.identifier, visibility: .all
      ) { handler in
        self.io.async {
          do { handler(try self.db.payload(e).image, nil) } catch { handler(nil, error) }
        }
        return nil
      }
    }
    return provider
  }
  func drop(tag: String? = nil, before: Entry? = nil) -> Bool {
    guard let entry = drag, items.contains(entry) else { return false }
    drag = nil
    if let tag {
      update(entry) { if !$0.tags.contains(tag) { $0.tags.append(tag) } }
    } else if let before, let i = items.firstIndex(of: before), before.id != entry.id {
      filter.manual = true
      var ordered = items
      ordered.removeAll { $0.id == entry.id }
      ordered.insert(entry, at: min(i, ordered.count))
      let position = ordered.firstIndex(of: entry)!
      let upper = position > 0 ? ordered[position - 1].rank : ((ordered.first?.rank ?? 0) + 2)
      let lower = position + 1 < ordered.count ? ordered[position + 1].rank : upper - 2
      if upper > lower + 0.000001 {
        update(entry) { $0.rank = (upper + lower) / 2 }
      } else {
        let group = ordered
        perform {
          for (n, e) in group.enumerated() where e.rank != Double(group.count - n) {
            var updated = e
            updated.rank = Double(group.count - n)
            try self.db.save(self.db.payload(e), info: updated, edit: true)
          }
          DispatchQueue.main.async { self.changed() }
        }
      }
    }
    return true
  }
}
