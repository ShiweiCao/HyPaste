import QuickLook
import SwiftUI

final class Panel: NSPanel, NSWindowDelegate {
  unowned let model: Controller
  override var canBecomeKey: Bool { !model.test }
  init(_ model: Controller) {
    self.model = model
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 1100, height: 400),
      styleMask: [.nonactivatingPanel, .borderless, .resizable], backing: .buffered, defer: false)
    isOpaque = false
    backgroundColor = .clear
    level = .floating
    isFloatingPanel = true
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    isMovableByWindowBackground = true
    hasShadow = true
    minSize = NSSize(width: 720, height: 360)
    contentView = NSHostingView(rootView: Home(m: model))
    delegate = self
  }
  func present(_ list: Bool) {
    let bounds =
      (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?
      .visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let key = list ? "listSize" : "cardSize"
    var size = NSSizeFromString(model.prefs.string(forKey: key) ?? "")
    if size.width < 720 { size = NSSize(width: list ? 880 : 1180, height: list ? 530 : 400) }
    if model.settings { size = NSSize(width: 830, height: 590) }
    let w = min(size.width, bounds.width - 32)
    let h = min(size.height, bounds.height - 32)
    let y = list || model.settings ? bounds.midY - h / 2 : bounds.minY + 16
    setFrame(NSRect(x: bounds.midX - w / 2, y: y, width: w, height: h), display: true)
    // Render test windows without intercepting typing or mouse input in other apps.
    if model.test {
      ignoresMouseEvents = true
      alphaValue = 0
      orderFrontRegardless()
      return
    }
    makeKeyAndOrderFront(nil)
    DispatchQueue.main.async {
      if !self.model.settings { self.makeFirstResponder(self.model.search) }
    }
  }
  func windowDidEndLiveResize(_ notification: Notification) {
    if !model.settings {
      model.prefs.set(NSStringFromSize(frame.size), forKey: model.list ? "listSize" : "cardSize")
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      guard let self, !self.isKeyWindow, self.isVisible, !self.model.dialog,
        self.model.quickURL == nil, self.model.sender == nil, !self.model.test
      else { return }
      self.model.close()
    }
  }
  // Select on the first press, before SwiftUI waits for a possible double click.
  // Keep normal event dispatch for menus, drag & drop and the double-click action.
  func selectOnPress(_ event: NSEvent) {
    guard event.type == .leftMouseDown, event.clickCount == 1,
      !event.modifierFlags.contains(.control), !model.settings, model.preview == nil,
      model.quickURL == nil, !model.dialog, let deck = model.scroll as? DeckScroll,
      let view = contentView
    else { return }
    var hit = view.hitTest(
      view.superview?.convert(event.locationInWindow, from: nil)
        ?? event.locationInWindow)
    while let current = hit, current !== view {
      if current is NSControl { return }
      if let host = current as? NSHostingView<ClipCell>, host.superview === deck.canvas {
        let entry = host.rootView.e
        guard model.canAccess(entry) else { return }
        model.select(entry, flags: event.modifierFlags)
        deck.render()
        return
      }
      hit = current.superview
    }
  }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown { selectOnPress(event) }
    guard event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true else {
      super.sendEvent(event)
      return
    }
    let flags = event.modifierFlags
    if event.keyCode == 51, flags.intersection([.command, .control, .option, .shift]).isEmpty {
      let editing =
        model.searchClicked
        || (model.search?.currentEditor() != nil && model.search?.stringValue.isEmpty == false)
      if !model.settings && model.preview == nil && model.quickURL == nil && !model.dialog
        && !editing
      {
        if !event.isARepeat && !model.loading { model.delete(model.chosen) }
        return
      }
      super.sendEvent(event)
      return
    }
    let cmd = flags.contains(.command)
    let shift = flags.contains(.shift)
    if event.keyCode == 53 {
      model.escape()
      return
    }
    if cmd, let text = event.charactersIgnoringModifiers {
      let actions = [
        "x": "cut:", "c": "copy:", "v": "paste:", "a": "selectAll:", "z": shift ? "redo:" : "undo:",
      ]
      if let action = actions[text],
        NSApp.sendAction(NSSelectorFromString(action), to: nil, from: self)
      {
        return
      }
      if !model.settings, let i = Int(text), i > 0, i <= min(9, model.items.count) {
        model.paste([model.items[i - 1]])
        return
      }
    }
    if !model.settings {
      switch event.keyCode {
      case 123, 126:
        model.move(-1, extend: shift)
        return
      case 124, 125:
        model.move(1, extend: shift)
        return
      case 36, 76:
        model.paste(model.chosen, mode: shift ? "纯文本" : "")
        return
      case 49:
        if !shift {
          if model.preview != nil {
            model.escape()
          } else if let e = model.current {
            model.showPreview(e)
          }
          return
        }
      default: break
      }
      if !(firstResponder is NSTextView), !cmd { makeFirstResponder(model.search) }
    }
    super.sendEvent(event)
  }
}
final class SearchField: NSSearchField {
  weak var model: Controller?
  override func mouseDown(with event: NSEvent) {
    model?.searchClicked = true
    super.mouseDown(with: event)
  }
}

struct SearchBox: NSViewRepresentable {
  let m: Controller
  let text: String
  class Handler: NSObject, NSSearchFieldDelegate {
    unowned let m: Controller
    init(_ m: Controller) { self.m = m }
    func controlTextDidChange(_ obj: Notification) {
      guard let field = obj.object as? NSSearchField,
        (field.currentEditor() as? NSTextView)?.hasMarkedText() != true
      else { return }
      m.searchClicked = true
      m.filter.query = field.stringValue
      m.reload()
    }
  }
  func makeCoordinator() -> Handler { Handler(m) }
  func makeNSView(context: Context) -> NSSearchField {
    let field = SearchField()
    field.model = m
    field.placeholderString = "搜索内容、来源或标签"
    field.delegate = context.coordinator
    field.focusRingType = .none
    field.controlSize = .large
    m.search = field
    return field
  }
  func updateNSView(_ field: NSSearchField, context: Context) {
    if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
      field.stringValue = text
    }
  }
}
class Canvas: NSView { override var isFlipped: Bool { true } }
final class DeckScroll: NSScrollView {
  var vertical = false
  let canvas = Canvas()
  var cells = [Int: NSHostingView<ClipCell>]()
  weak var model: Controller?
  var revision = -1
  var updating = false
  override init(frame: NSRect) {
    super.init(frame: frame)
    drawsBackground = false
    documentView = canvas
    scrollerStyle = .overlay
    contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(render), name: NSView.boundsDidChangeNotification,
      object: contentView)
  }
  required init?(coder: NSCoder) { fatalError() }
  var step: CGFloat { vertical ? 69 : 226 }
  override func scrollWheel(with event: NSEvent) {
    if !vertical {
      let delta =
        abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        ? event.scrollingDeltaY : event.scrollingDeltaX
      let x = contentView.bounds.minX - delta * (event.hasPreciseScrollingDeltas ? 1 : 20)
      contentView.scroll(
        to: NSPoint(x: max(0, min(canvas.frame.width - contentSize.width, x)), y: 0))
      reflectScrolledClipView(contentView)
    } else {
      super.scrollWheel(with: event)
    }
  }
  override func layout() {
    super.layout()
    render()
  }
  @objc func render() {
    guard !updating, let m = model, contentSize.width > 1, contentSize.height > 1 else { return }
    updating = true
    defer { updating = false }
    let n = m.items.count
    let length = step * CGFloat(n) + (vertical ? 8 : 28)
    let size = NSSize(
      width: vertical ? contentSize.width : max(length, contentSize.width),
      height: vertical ? max(length, contentSize.height) : contentSize.height)
    if canvas.frame.size != size { canvas.setFrameSize(size) }
    if revision != m.revision && n > 0 {
      revision = m.revision
      let i = m.items.firstIndex { $0.id == m.selected.last } ?? 0
      let viewport = vertical ? contentSize.height : contentSize.width
      let start = CGFloat(i) * step + (vertical ? 4 : 18)
      let origin = vertical ? contentView.bounds.minY : contentView.bounds.minX
      var dest = origin
      if m.anchor != nil {
        dest = start + (step - viewport) / 2
      } else if start < origin + 6 || i == 0 {
        dest = start - 18
      } else if start + step > origin + viewport {
        dest = start + step - viewport + 4
      }
      dest = max(0, min(length - viewport, dest))
      contentView.scroll(to: vertical ? NSPoint(x: 0, y: dest) : NSPoint(x: dest, y: 0))
    }
    let region = contentView.bounds
    let first = max(0, Int((vertical ? region.minY : region.minX) / step) - 1)
    let end = min(n, Int((vertical ? region.maxY : region.maxX) / step) + 2)
    let range = min(first, end)..<end
    for index in Array(cells.keys) where !range.contains(index) {
      cells.removeValue(forKey: index)?.removeFromSuperview()
    }
    for index in range {
      let e = m.items[index]
      let frame =
        vertical
        ? NSRect(x: 10, y: CGFloat(index) * step + 4, width: max(1, size.width - 20), height: 63)
        : NSRect(x: CGFloat(index) * step + 20, y: 10, width: 212, height: max(1, size.height - 20))
      let cell = ClipCell(
        m: m, e: e, index: index, row: vertical, selected: m.selected.contains(e.id),
        located: m.anchor?.id == e.id, visible: e.kind != .link || frame.intersects(region))
      let host: NSHostingView<ClipCell>
      if let old = cells[index] {
        host = old
        if !old.rootView.same(cell) { old.rootView = cell }
      } else {
        host = NSHostingView(rootView: cell)
        host.sizingOptions = []
        cells[index] = host
        canvas.addSubview(host)
      }
      host.frame = frame
    }
    if n > 0 && end == n && m.canLoad && !m.loading {
      DispatchQueue.main.async { [weak m] in m?.reload(more: true) }
    }
  }
}
struct Deck: NSViewRepresentable {
  @ObservedObject var m: Controller
  func makeNSView(context: Context) -> DeckScroll { DeckScroll(frame: .zero) }
  func updateNSView(_ v: DeckScroll, context: Context) {
    v.model = m
    m.scroll = v
    v.vertical = m.list
    v.hasVerticalScroller = m.list
    v.hasHorizontalScroller = false
    v.render()
  }
}
struct Home: View {
  @ObservedObject var m: Controller
  @Environment(\.accessibilityReduceTransparency) var solid
  var body: some View {
    VStack(spacing: 0) {
      if m.settings {
        Preferences(m: m)
      } else {
        toolbar
        if let e = m.anchor {
          HStack {
            Button("‹  返回搜索结果") { m.restore() }.fontWeight(.medium)
            Text(
              e.time.formatted(
                .dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()) + " · "
                + e.machine
            ).foregroundStyle(.secondary)
            Spacer()
            Toggle(
              "仅此设备",
              isOn: Binding(
                get: { !m.filter.device.isEmpty },
                set: {
                  m.filter.device = $0 ? e.device : ""
                  m.reload()
                })
            ).toggleStyle(.checkbox)
          }.padding(.horizontal, 20).padding(.bottom, 8)
        }
        if m.items.isEmpty {
          ContentUnavailableView(
            m.filter == Filter() ? "还没有复制记录" : "没有找到相关内容", systemImage: "doc.on.clipboard",
            description: Text(m.filter == Filter() ? "复制文字、图片或文件后，在这里查看。" : "试试其他关键词或筛选条件。")
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if m.list {
          HStack(spacing: 6) {
            Deck(m: m).frame(minWidth: 290, maxWidth: 375)
            if let e = m.current {
              ClipCell(
                m: m, e: e, index: -1, row: false, selected: false, located: m.anchor?.id == e.id
              ).id(e.id).padding(.trailing, 18).padding(.vertical, 8)
            }
          }
        } else {
          Deck(m: m)
        }
        Divider().padding(.top, 8)
        footer
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        solid
          ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial)
      )
      .overlayPreferenceValue(PrivateButtonAnchor.self) { anchor in
        if let anchor, m.tipVisible, let help = m.privateTabHelp, !m.settings, m.preview == nil {
          GeometryReader { proxy in
            let rect = proxy[anchor]
            let x = min(proxy.size.width - 240, max(0, rect.midX - 120))
            PrivateTooltip(text: help).offset(x: x, y: rect.maxY + 6)
          }.allowsHitTesting(false)
        }
      }
      .overlay { if let e = m.preview { preview(e) } }
      .clipShape(RoundedRectangle(cornerRadius: 24))
      .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.38)))
      .quickLookPreview($m.quickURL)
      .environment(\.locale, Locale(identifier: "zh_CN"))
  }
  @ViewBuilder func preview(_ e: Entry) -> some View {
    let imagePreview = e.kind == .image || e.kind == .files
    VStack(spacing: imagePreview ? 0 : nil) {
      HStack {
        Text(e.kind.rawValue).bold()
        Spacer()
        Text(e.source + " · " + e.machine + " · " + e.time.formatted())
        Button("完成") { m.escape() }
      }.padding()
      if imagePreview {
        Thumbnail(m: m, e: e, expanded: true).id(e.hash)
      } else if e.kind == .link {
        LinkFace(model: m, links: m.links, entry: e, fullText: m.largeText)
          .clipShape(RoundedRectangle(cornerRadius: 16))
          .padding([.horizontal, .bottom], 20)
      } else {
        ScrollView {
          Text(m.largeText).font(.system(size: 18)).textSelection(.enabled).frame(
            maxWidth: .infinity, alignment: .leading
          ).padding(28)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        imagePreview
          ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.thickMaterial))
  }
  func chip(
    _ name: String, _ symbol: String, _ active: Bool, isPrivate: Bool = false,
    tag: Bool = false, action: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 6) {
      if tag {
        Circle().fill(tagColor(name)).frame(width: 9, height: 9)
      } else {
        Image(systemName: symbol)
      }
      Text(name).lineLimit(1)
    }
    .fontWeight(active ? .semibold : .regular)
    .padding(.horizontal, 11).padding(.vertical, 8)
    .background(
      active ? Color(nsColor: .controlBackgroundColor) : .clear,
      in: RoundedRectangle(cornerRadius: 10)
    )
    .foregroundStyle(active ? Color.indigo : .primary)
    .contentShape(Rectangle())
    .accessibilityHidden(true)
    .overlay {
      TabSurface(model: m, title: name, active: active, isPrivate: isPrivate, action: action)
    }
  }
  var toolbar: some View {
    HStack(spacing: 12) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
          chip(
            "全部", "clock.arrow.circlepath",
            !m.filter.privateOnly && m.filter.tag.isEmpty && !m.filter.favorites
          ) {
            m.back = nil
            m.anchor = nil
            m.apply(Filter())
          }
          chip("收藏", "star.fill", m.filter.favorites) { m.apply(Filter(favorites: true)) }
          chip("私密", m.privateUnlocked ? "lock.open" : "lock", m.onPrivateTab, isPrivate: true) {
            m.selectPrivateTab()
          }.anchorPreference(key: PrivateButtonAnchor.self, value: .bounds) { $0 }
          ForEach(m.tags, id: \.self) { tag in
            chip(tag, "", m.filter.tag == tag, tag: true) {
              m.apply(Filter(tag: tag, privateOnly: m.filter.privateOnly))
            }.dropDestination(for: String.self) { _, _ in m.drop(tag: tag) }
          }
        }
      }
      SearchBox(m: m, text: m.filter.query).frame(width: 204, height: 30)
      filters
      Button {
        m.layout()
      } label: {
        Image(systemName: m.list ? "rectangle.split.3x1" : "list.bullet")
      }.help("切换布局")
      Button {
        m.newText()
      } label: {
        Image(systemName: "plus")
      }.help("新建文本")
      Button {
        m.settings = true
        m.panel.present(m.list)
      } label: {
        Image(systemName: "gearshape")
      }.help("设置")
    }.buttonStyle(.plain).font(.system(size: 14)).padding(.horizontal, 21).padding(.top, 17)
      .padding(.bottom, 10)
  }
  var filters: some View {
    Menu {
      Button("清除筛选") { m.apply(Filter()) }
      Menu("类型") {
        ForEach(Kind.allCases, id: \.self) { k in
          Button(k.rawValue) {
            m.filter.kind = k
            m.reload()
          }
        }
      }
      Menu("来源") {
        ForEach(m.sources, id: \.self) { s in
          Button(s) {
            m.filter.source = s
            m.reload()
          }
        }
      }
      Menu("设备") {
        ForEach(m.devices.keys.sorted(), id: \.self) { d in
          Button(m.devices[d] ?? d) {
            m.filter.device = d
            m.reload()
          }
        }
      }
      Button("选择日期…") { m.dateFilter() }
      Button(m.filter.manual ? "按复制时间排序" : "手动排序") {
        m.filter.manual.toggle()
        m.reload()
      }
      Button("私密分组…") { m.openPrivate() }
    } label: {
      Image(systemName: "line.3.horizontal.decrease.circle")
    }.menuStyle(.borderlessButton).fixedSize().help("筛选和排序")
  }
  var footer: some View {
    HStack(spacing: 15) {
      Button {
        m.settings = true
        m.panel.present(m.list)
      } label: {
        Label(m.cloud ? m.syncStatus : "仅本机", systemImage: m.cloud ? "icloud" : "icloud.slash")
      }.buttonStyle(.plain)
      Text(status).lineLimit(1).foregroundStyle(Color.indigo)
      Spacer()
      if let progress = m.fileProgress {
        ProgressView(progress).frame(width: 110)
        Button("取消") { progress.cancel() }
      }
      if !m.queue.isEmpty || !m.done.isEmpty { queueMenu }
      if !m.pasteAuthorized {
        Button("启用自动粘贴…") { m.enablePaste() }.foregroundStyle(.indigo).buttonStyle(.plain)
          .help("允许轻贴使用辅助功能，将记录粘贴到原窗口的光标处")
      } else {
        Text(m.list ? "↑ ↓  切换" : "← →  切换")
      }
      Text("空格  预览")
      Text("↵  粘贴")
    }.foregroundStyle(.secondary).font(.system(size: 12)).padding(.horizontal, 22).frame(height: 45)
  }
  var status: String {
    if !m.hint.isEmpty { return m.hint }
    if m.clip.paused { return "记录已暂停" }
    if m.selected.count > 1 { return "已选 \(m.selected.count) 项" }
    let f = m.filter
    let labels = [
      f.privateOnly ? "私密" : "", f.manual ? "手动排序" : "", f.kind?.rawValue ?? "", f.source,
      m.devices[f.device] ?? "", f.day?.formatted(date: .numeric, time: .omitted) ?? "",
    ]
    return (labels.filter { !$0.isEmpty } + ["\(m.items.count)\(m.canLoad ? "+" : "") 条内容"]).joined(
      separator: " · ")
  }
  var queueMenu: some View {
    Menu("队列 · \(m.queue.count)") {
      Button("粘贴下一条  ⌥⌘" + (m.prefs.string(forKey: "next") ?? "V")) { m.next() }
      Button("反转") { m.queue.reverse() }
      Button("撤销上一步") {
        if let e = m.done.popLast() {
          m.queue.insert(e, at: 0)
          m.bindQueue()
        }
      }.disabled(m.done.isEmpty)
      Button("清空并退出") {
        m.queue = []
        m.done = []
        m.bindQueue()
      }
      Divider()
      ForEach(Array(m.queue.indices), id: \.self) { i in
        Button("移到首位 · " + String(m.queue[i].caption.prefix(26))) {
          let e = m.queue.remove(at: i)
          m.queue.insert(e, at: 0)
        }
      }
    }.fixedSize()
  }
}
func tagColor(_ name: String) -> Color {
  let palette: [Color] = [.purple, .teal, .orange, .pink, .blue, .green]
  return palette[name.utf8.reduce(0) { $0 + Int($1) } % palette.count]
}
