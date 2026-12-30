import QuickLook
import SwiftUI

enum CardSize: String, CaseIterable {
  case small, medium, large

  var size: NSSize {
    switch self {
    case .small: NSSize(width: 176, height: 220)
    case .medium: NSSize(width: 212, height: 266)
    case .large: NSSize(width: 256, height: 320)
    }
  }
  var title: String {
    switch self {
    case .small: "小"
    case .medium: "中"
    case .large: "大"
    }
  }
}

final class Panel: NSPanel, NSWindowDelegate {
  static let heightReduction: CGFloat = 46
  static let minimumSize = NSSize(width: 720, height: 314)
  // The toolbar and the card area's top and bottom margins.
  static let cardChromeHeight: CGFloat = 88
  static let locationHeight: CGFloat = 28
  static let facetHeight: CGFloat = 29
  unowned let model: Controller
  private(set) var commandHeld = false
  private var imageHoverOwner: ObjectIdentifier?
  private var imageHoverWork: DispatchWorkItem?
  private(set) var imageHoverWindow: NSPanel?
  weak var shortcutRecorder: ShortcutRecorderControl?
  override var canBecomeKey: Bool { !model.test }
  init(_ model: Controller) {
    self.model = model
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 354),
      styleMask: [.nonactivatingPanel, .borderless, .resizable], backing: .buffered, defer: false)
    isOpaque = false
    backgroundColor = .clear
    level = .floating
    isFloatingPanel = true
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    isMovableByWindowBackground = true
    hasShadow = true
    minSize = Self.minimumSize
    contentView = NSHostingView(rootView: Home(m: model))
    delegate = self
  }
  private var screenBounds: NSRect {
    (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?
      .visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
  }
  func present(_ list: Bool) {
    showShortcutHints(false)
    dismissImageHover()
    let bounds = screenBounds
    updateMinimum(list: list)
    let size = model.settings ? NSSize(width: 830, height: 590) : size(forList: list)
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
  private func sizeKey(_ list: Bool) -> String { list ? "listPanelSize" : "cardPanelSize" }
  private var cardHeightAdjustment: CGFloat {
    model.cardSize.size.height - CardSize.medium.size.height
      + (model.anchor == nil ? 0 : Self.locationHeight)
      + (model.filter.hasFacets ? Self.facetHeight : 0)
  }
  private var minimumCardHeight: CGFloat {
    CardSize.medium.size.height + Self.cardChromeHeight + cardHeightAdjustment
  }
  private func updateMinimum(list: Bool) {
    var minimum = Self.minimumSize
    if !list && !model.settings { minimum.height = minimumCardHeight }
    if minSize != minimum { minSize = minimum }
  }
  func size(forList list: Bool) -> NSSize {
    let stored = model.prefs.string(forKey: sizeKey(list))
    let legacy = stored == nil ? model.prefs.string(forKey: list ? "listSize" : "cardSize") : nil
    var size = NSSizeFromString(stored ?? legacy ?? "")
    if !size.width.isFinite || !size.height.isFinite || size.width < Self.minimumSize.width
      || size.height <= 0
    {
      return NSSize(width: list ? 880 : 1180, height: list ? 484 : minimumCardHeight)
    }
    if legacy != nil { size.height -= Self.heightReduction }
    size.height = list ? max(Self.minimumSize.height, size.height)
      : max(minimumCardHeight, size.height + cardHeightAdjustment)
    return size
  }
  func adjustForAccessoryRows() {
    guard isVisible, !model.list, !model.settings else { return }
    updateMinimum(list: false)
    let bounds = screen?.visibleFrame ?? screenBounds
    var target = frame
    target.size.height = min(size(forList: false).height, bounds.height - 32)
    target.origin.y = min(target.minY, bounds.maxY - 16 - target.height)
    if target != frame { setFrame(target, display: true) }
  }
  func windowDidEndLiveResize(_ notification: Notification) {
    if !model.settings {
      var size = frame.size
      // Store the equivalent medium, unlocated height so changes in preset retain the extra space.
      if !model.list { size.height -= cardHeightAdjustment }
      model.prefs.set(NSStringFromSize(size), forKey: sizeKey(model.list))
    }
  }
  func windowDidResignKey(_ notification: Notification) {
    model.cancelShortcutRecording()
    showShortcutHints(false)
    dismissImageHover()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      guard let self, !self.isKeyWindow, self.isVisible, !self.model.dialog,
        self.model.quickURL == nil, self.model.sender == nil, !self.model.test
      else { return }
      self.model.close()
    }
  }
  override func orderOut(_ sender: Any?) {
    model.cancelShortcutRecording()
    showShortcutHints(false)
    dismissImageHover()
    super.orderOut(sender)
  }
  private func showShortcutHints(_ held: Bool) {
    guard commandHeld != held else { return }
    commandHeld = held
    (model.scroll as? DeckScroll)?.render()
  }
  func beginImageHover(
    _ entry: Entry, owner: ObjectIdentifier, image: @escaping () -> NSImage?
  ) {
    guard imageHoverOwner != owner, canHover(entry) else { return }
    dismissImageHover()
    imageHoverOwner = owner
    let session = model.session
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.imageHoverOwner == owner else { return }
      self.imageHoverWork = nil
      guard session == self.model.session, self.canHover(entry), let asset = image() else { return }
      self.showImageHover(asset)
    }
    imageHoverWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
  }
  private func canHover(_ entry: Entry) -> Bool {
    isVisible && (isKeyWindow || model.test) && !model.settings && !model.dialog
      && model.preview == nil && model.quickURL == nil && model.sender == nil && model.canAccess(entry)
  }
  func dismissImageHover(owner: ObjectIdentifier? = nil) {
    guard let active = imageHoverOwner, owner == nil || owner == active else { return }
    imageHoverOwner = nil
    imageHoverWork?.cancel()
    imageHoverWork = nil
    if let window = imageHoverWindow {
      window.orderOut(nil)
      if window.parent === self { removeChildWindow(window) }
      (window.contentView as? NSImageView)?.image = nil
    }
  }
  private func showImageHover(_ image: NSImage) {
    guard image.size.width > 0, image.size.height > 0 else { return }
    let bounds = screenBounds.insetBy(dx: 12, dy: 12)
    let scale = min(min(bounds.width, 460) / image.size.width,
      min(bounds.height, 360) / image.size.height)
    let size = NSSize(width: max(100, image.size.width * scale), height: max(84, image.size.height * scale))
    let cursor = NSEvent.mouseLocation
    let x = max(bounds.minX, min(cursor.x - size.width / 2, bounds.maxX - size.width))
    let above = cursor.y + 14
    let y = above + size.height <= bounds.maxY ? max(bounds.minY, above)
      : max(bounds.minY, cursor.y - size.height - 14)
    let window = imageHoverWindow ?? makeImageHoverWindow()
    window.appearance = effectiveAppearance
    if let view = window.contentView as? NSImageView {
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      }
      view.image = image
    }
    window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    addChildWindow(window, ordered: .above)
    window.orderFront(nil)
  }
  private func makeImageHoverWindow() -> NSPanel {
    let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    window.ignoresMouseEvents = true
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.alphaValue = model.test ? 0 : 1
    let view = NSImageView()
    view.imageScaling = .scaleProportionallyUpOrDown
    view.wantsLayer = true
    view.layer?.cornerRadius = 10
    view.layer?.masksToBounds = true
    window.contentView = view
    imageHoverWindow = window
    return window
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
    if model.shortcutRecording != nil {
      switch event.type {
      case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
        if event.type == .scrollWheel
          || shortcutRecorder?.containsPoint(inWindow: event.locationInWindow) != true
        {
          model.cancelShortcutRecording()
        }
      default: break
      }
      if model.recordShortcutEvent(event) { return }
    }
    switch event.type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown:
      dismissImageHover()
    default: break
    }
    if event.type == .flagsChanged {
      showShortcutHints(isVisible && !model.settings && event.modifierFlags.contains(.command))
    }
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
      if text.lowercased() == "g", flags.intersection([.control, .option, .shift]).isEmpty,
        !model.settings, model.preview == nil, model.quickURL == nil, !model.dialog,
        let entry = model.current
      {
        model.locate(entry)
        return
      }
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
      self, selector: #selector(viewportChanged), name: NSView.boundsDidChangeNotification,
      object: contentView)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func viewportChanged() {
    model?.panel.dismissImageHover()
    render()
  }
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
    let card = m.cardSize.size
    let step: CGFloat = vertical ? 69 : card.width + 14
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
    let cardHeight = min(card.height, max(1, size.height - 20))
    let cardY = max(10, (size.height - cardHeight) / 2)
    let query = m.filter.query
    let excerpts = m.searchDisplay.query == query ? m.searchDisplay.excerpts : [:]
    for index in Array(cells.keys) where !range.contains(index) {
      cells.removeValue(forKey: index)?.removeFromSuperview()
    }
    for index in range {
      let e = m.items[index]
      let selectionIndex = m.selected.firstIndex(of: e.id)
      let frame =
        vertical
        ? NSRect(x: 10, y: CGFloat(index) * step + 4, width: max(1, size.width - 20), height: 63)
        : NSRect(x: CGFloat(index) * step + 20, y: cardY, width: card.width, height: cardHeight)
      let cell = ClipCell(
        m: m, e: e, index: index, row: vertical, selected: selectionIndex != nil,
        located: m.anchor?.id == e.id,
        visible: (e.kind != .link && (e.details != nil || !EntryDetails.supports(e.kind)))
          || frame.intersects(region),
        compact: !vertical && m.cardSize == .small,
        selectionOrder: m.selected.count > 1 ? selectionIndex.map { $0 + 1 } : nil,
        searchQuery: query, searchExcerpt: excerpts[e.id], shortcutEmphasized: index < 9 && m.panel.commandHeld)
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
  @Environment(\.colorScheme) var scheme
  var body: some View {
    VStack(spacing: 0) {
      if m.settings {
        Preferences(m: m)
      } else {
        toolbar
        if m.filter.hasFacets { filterChips }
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
            .frame(height: m.list ? nil : Panel.locationHeight)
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
                m: m, e: e, index: -1, row: false, selected: false, located: m.anchor?.id == e.id,
                searchQuery: m.filter.query,
                searchExcerpt: m.searchDisplay.query == m.filter.query ? m.searchDisplay.excerpts[e.id] : nil
              ).id(e.id).padding(.trailing, 18).padding(.vertical, 8)
            }
          }
        } else {
          Deck(m: m)
        }
      }
    }.padding(.bottom, m.settings ? 0 : 8)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        Text(e.displaySource + " · " + e.machine + " · " + e.time.formatted())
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
        Circle().fill(Color(nsColor: (m.tagColors[name] ?? .automatic(name)).color))
          .frame(width: 9, height: 9)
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
      TabSurface(
        model: m, title: name, active: active, isPrivate: isPrivate,
        customTag: tag ? CustomTag(name: name, locked: m.filter.privateOnly) : nil, action: action)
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
      if m.selected.count > 1 {
        Text("已选 \(m.selected.count) 项").monospacedDigit().foregroundStyle(Color.indigo).fixedSize()
      }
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
      activity
      Button {
        m.openSettings(sync: true)
      } label: {
        Image(systemName: m.cloud ? "icloud" : "icloud.slash")
      }.help(m.syncStatus).accessibilityLabel("iCloud · \(m.syncStatus)")
      Button {
        m.openSettings()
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
        .foregroundStyle(m.filter.hasFacets ? Color.indigo : Color.primary)
    }.menuStyle(.borderlessButton).fixedSize().help("筛选和排序")
  }
  var filterChips: some View {
    let f = m.filter
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        if let kind = f.kind { filterChip(kind.rawValue, facet: .kind) }
        if !f.source.isEmpty { filterChip(f.source, facet: .source) }
        if !f.device.isEmpty { filterChip(m.devices[f.device] ?? f.device, facet: .device) }
        if let day = f.day { filterChip(day.formatted(date: .numeric, time: .omitted), facet: .day) }
        if f.manual { filterChip("手动排序", facet: .manual) }
      }.padding(.horizontal, 21).padding(.bottom, 5)
    }.frame(height: Panel.facetHeight)
  }
  func filterChip(_ title: String, facet: Filter.Facet) -> some View {
    Button {
      m.filter.remove(facet)
      m.reload()
    } label: {
      HStack(spacing: 6) {
        Text(title).lineLimit(1)
        Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
      }.font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.indigo.opacity(0.11), in: Capsule())
    }.buttonStyle(.plain)
      .foregroundStyle(scheme == .dark ? Color(red: 0.72, green: 0.70, blue: 1) : .indigo)
      .help("清除 \(title)").accessibilityLabel("清除 \(title)")
  }
  @ViewBuilder var activity: some View {
    if !m.pasteAuthorized {
      Button {
        m.enablePaste()
      } label: {
        Image(systemName: "keyboard.badge.ellipsis").foregroundStyle(Color.indigo)
      }.help("启用自动粘贴…").accessibilityLabel("启用自动粘贴")
    }
    if let progress = m.fileProgress {
      ProgressView(progress).controlSize(.small).frame(width: 32)
        .accessibilityLabel("保存副本进度")
    }
    if !activitySummary.isEmpty {
      Menu {
        if !m.hint.isEmpty {
          Text(m.hint)
          Button("清除提示") { m.hint = "" }
        }
        if let progress = m.fileProgress {
          Button("取消保存副本") { progress.cancel() }.disabled(progress.isCancelled)
        }
        if m.clip.paused {
          Button("恢复记录") { m.pause(0) }
        }
        if !m.queue.isEmpty || !m.done.isEmpty { queueMenu }
      } label: {
        Image(systemName: activityIcon).foregroundStyle(m.hint.isEmpty ? Color.primary : Color.orange)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(activitySummary).accessibilityLabel(activitySummary)
    }
  }
  var activitySummary: String {
    let labels = [
      m.hint,
      m.clip.paused ? "记录已暂停" : "",
      m.queue.isEmpty && m.done.isEmpty ? "" : "队列 · \(m.queue.count)",
      m.fileProgress == nil ? "" : "保存副本中",
    ]
    return labels.filter { !$0.isEmpty }.joined(separator: " · ")
  }
  var activityIcon: String {
    if !m.hint.isEmpty { return "info.circle.fill" }
    if m.fileProgress != nil { return "arrow.down.circle" }
    if m.clip.paused { return "pause.circle" }
    return "list.number"
  }
  var queueMenu: some View {
    Menu("队列 · \(m.queue.count)") {
      Button("粘贴下一条" + (m.queue.isEmpty ? "" : m.shortcutMenuSuffix(.next))) { m.next() }
        .disabled(m.queue.isEmpty)
      Button("反转") { m.queue.reverse() }.disabled(m.queue.count < 2)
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
