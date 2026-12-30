import AppKit

func sampleData(_ m: Controller) throws {
  let base = Date()
  let examples = [
    ("备忘录", "com.apple.Notes", "出发前清单", "确认高铁票\n检查相机电量\n带上转换插头\n护照和登机牌", ["旅行"]),
    ("Keynote 讲演", "com.apple.iWork.Keynote", "", "#66F", ["设计"]),
    ("Safari 浏览器", "com.apple.Safari", "", "https://studio.invalid/journal", ["灵感"]),
    (
      "终端", "com.apple.Terminal", "",
      "// Swift\nlet route = \"杭州\"\n\nfunc depart() {\n    print(route)\n}", ["开发"]
    ),
    ("信息", "com.apple.MobileSMS", "值机座位", "18A", ["旅行"]),
    ("Safari 浏览器", "com.apple.Safari", "", "AA123", ["旅行"]),
    ("备忘录", "com.apple.Notes", "周末", "在西湖边等日出", []),
    ("邮件", "com.apple.mail", "预订编号", "Q8WK2P", ["旅行"]),
    ("Safari 浏览器", "com.apple.Safari", "", "AA123", ["旅行"]),
    ("备忘录", "com.apple.Notes", "", "带上身份证", []),
  ]
  for (i, x) in examples.enumerated() {
    try m.db.save(
      Payload(text: x.3),
      info: Entry(
        source: x.0, bundle: x.1,
        time: base.addingTimeInterval(-Double(i * 145 + (i > 6 ? 432000 : 0))), title: x.2,
        tags: x.4))
  }
}
func after(_ seconds: Double, _ block: @escaping () -> Void) {
  DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
}
func screens(_ m: Controller) throws {
  try sampleData(m)
  let privateItem = try m.db.save(
    Payload(text: "仅供测试的私密内容"), info: Entry(tags: ["仅自己"], locked: true))
  let dest = try directory(
    URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Reports"))
  func shot(_ name: String, window: NSWindow? = nil) {
    guard let view = (window ?? m.panel).contentView,
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { exit(2) }
    view.cacheDisplay(in: view.bounds, to: rep)
    do {
      try rep.representation(using: .png, properties: [:])!.write(
        to: dest.appendingPathComponent(name + ".png"))
    } catch { exit(2) }
    print(name, m.items.count, m.selected.count, m.scroll?.documentVisibleRect ?? .zero)
  }
  func tabButtons(_ view: NSView) -> [TabButton] {
    if let tab = view as? TabButton { return [tab] }
    return view.subviews.flatMap(tabButtons)
  }
  func settingsScroll(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView, scroll.bounds.height > 300 { return scroll }
    return view.subviews.lazy.compactMap(settingsScroll).first
  }
  @MainActor func checkChangelogSettings() async throws {
    func changelogButton(in view: NSView) -> NSButton? {
      if let button = view as? NSButton, button.accessibilityIdentifier() == "settings.changelog" {
        return button
      }
      return view.subviews.lazy.compactMap(changelogButton).first
    }
    guard let view = m.panel.contentView, let scroll = settingsScroll(view),
      let document = scroll.documentView, let button = changelogButton(in: view)
    else { throw Failure("changelog settings controls") }
    let clip = scroll.contentView
    let initialOrigin = clip.bounds.origin
    func scrollTo(_ origin: NSPoint) {
      clip.scroll(to: origin)
      scroll.reflectScrolledClipView(clip)
    }
    defer { scrollTo(initialOrigin) }
    try require(!Changelog.current.entries.isEmpty, "changelog available in screen tests")
    let collapsedHeight = document.bounds.height
    try require(!button.isAccessibilityExpanded(), "changelog is collapsed by default")
    button.performClick(nil)
    try await Task.sleep(nanoseconds: 150_000_000)
    let row = clip.convert(button.bounds, from: button)
    let y = clip.isFlipped ? row.minY - 42 : row.maxY + 42 - clip.bounds.height
    scrollTo(NSPoint(x: initialOrigin.x, y: y))
    try await Task.sleep(nanoseconds: 120_000_000)
    try require(
      button.isAccessibilityExpanded()
        && document.bounds.height > collapsedHeight + CGFloat(Changelog.current.entries.count) * 15,
      "current changelog entries render inline")
    shot("settings-changelog")
    button.performClick(nil)
    try await Task.sleep(nanoseconds: 150_000_000)
    try require(
      !button.isAccessibilityExpanded() && abs(document.bounds.height - collapsedHeight) < 1,
      "changelog entries are removed after collapsing")
    print("PASS current changelog expands and collapses within settings")
  }
  @MainActor func checkPreviewModeHelp() async throws {
    func helpTarget(in view: NSView) -> PreviewModeHelpTarget? {
      if let target = view as? PreviewModeHelpTarget { return target }
      return view.subviews.lazy.compactMap(helpTarget).first
    }
    guard let view = m.panel.contentView, let scroll = settingsScroll(view),
      let document = scroll.documentView
    else { throw Failure("preview settings scroll view") }
    let clip = scroll.contentView
    let initialOrigin = clip.bounds.origin
    let allLinks = m.prefs.object(forKey: "previewAllLinks")
    let keywords = m.prefs.object(forKey: "previewKeywords")
    defer {
      m.prefs.set(allLinks, forKey: "previewAllLinks")
      m.prefs.set(keywords, forKey: "previewKeywords")
      m.links.resetPolicy()
      m.objectWillChange.send()
      scrollTo(initialOrigin.y)
    }
    func scrollTo(_ y: CGFloat) {
      clip.scroll(to: NSPoint(x: initialOrigin.x, y: y))
      scroll.reflectScrolledClipView(clip)
    }
    func settled() async throws {
      try await Task.sleep(nanoseconds: 120_000_000)
    }
    func snapshot(in region: NSRect) throws -> Data {
      guard let image = view.bitmapImageRepForCachingDisplay(in: region) else {
        throw Failure("preview help bitmap")
      }
      view.cacheDisplay(in: region, to: image)
      guard let png = image.representation(using: .png, properties: [:]) else {
        throw Failure("preview help screenshot data")
      }
      return png
    }
    func event(_ type: NSEvent.EventType, for target: PreviewModeHelpTarget) throws -> NSEvent {
      let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
      guard let event = NSEvent.enterExitEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
        userData: nil)
      else { throw Failure("preview help hover event") }
      return event
    }
    let warning = "将向网站发送完整路径和查询参数，可能包含密码、令牌或一次性验证码。"
    let cases = [
      (PreviewPolicy(), "只检查问号后的参数名，完整匹配且不区分大小写。命中任意一项时只预览站点首页。"),
      (PreviewPolicy(parseAll: true), warning),
      (PreviewPolicy(keywords: []), "敏感参数列表为空，所有链接都将解析。" + warning),
    ]
    let down: CGFloat = document.isFlipped ? 1 : -1
    scrollTo(initialOrigin.y + down * clip.bounds.height / 2)
    for (index, (policy, help)) in cases.enumerated() {
      m.previewPolicy = policy
      try await settled()
      guard let target = helpTarget(in: view) else { throw Failure("preview help target") }
      let y = target.convert(target.bounds, to: clip).midY
      scrollTo(y - clip.bounds.height / 2)
      try await settled()
      try require(
        target.window === m.panel && target.bounds.width > 20
          && target.visibleRect == target.bounds && target.trackingAreas.contains {
            $0.options.isSuperset(of: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect])
          }, """
          preview help tracking in the inactive panel, target \(target.bounds), visible \(target.visibleRect),
          attached \(target.window === m.panel), options \(target.trackingAreas.map { $0.options.rawValue }),
          scroll \(clip.bounds), target y \(y)
          """)
      for x in [target.bounds.minX + 2, target.bounds.midX, target.bounds.maxX - 2] {
        let point = target.convert(NSPoint(x: x, y: target.bounds.midY), to: view.superview)
        try require(view.hitTest(point) === target, "preview help icon and surrounding hit area")
      }
      let pickerPoint = target.convert(
        NSPoint(x: target.bounds.minX - 12, y: target.bounds.midY), to: view.superview)
      try require(view.hitTest(pickerPoint) !== target, "preview help leaves the picker hit area free")
      try require(
        PreviewSettings(m: m, showsModeHelp: .constant(false)).modeHelp == help,
        "preview help matches the current mode")
      let icon = target.convert(target.bounds, to: view)
      let region = NSRect(x: icon.maxX - 320, y: icon.midY - 90, width: 325, height: 180)
        .intersection(view.bounds)
      let hidden = try snapshot(in: region)
      let enter = try event(.mouseEntered, for: target)
      let exit = try event(.mouseExited, for: target)
      target.mouseEntered(with: enter)
      try await settled()
      let shown = try snapshot(in: region)
      try require(target.hovered && shown != hidden, "preview help bubble renders on hover")
      if index == 0 { shot("settings-preview-help") }
      target.mouseExited(with: exit)
      try await settled()
      let dismissed = try snapshot(in: region)
      try require(!target.hovered && dismissed == hidden, "preview help bubble clears on exit")

      target.mouseEntered(with: enter)
      try await settled()
      let origin = clip.bounds.origin.y
      let bottom = document.bounds.maxY - clip.bounds.height
      let farEdge = abs(y - document.bounds.minY) > abs(y - document.bounds.maxY)
        ? document.bounds.minY : bottom
      scrollTo(farEdge)
      try await settled()
      try require(
        !target.hovered && (target.window == nil || target.visibleRect.isEmpty),
        "scrolling away clears preview help")
      scrollTo(origin)
      try await settled()
      let returned = try snapshot(in: region)
      try require(returned == hidden, "preview help stays hidden after scrolling back")
    }
    print("PASS preview help tracking / filter and warning text / hover / scroll cleanup")
  }
  func shortcutControl(_ action: ShortcutAction, in view: NSView) -> ShortcutRecorderControl? {
    if let control = view as? ShortcutRecorderControl, control.action == action { return control }
    return view.subviews.lazy.compactMap { shortcutControl(action, in: $0) }.first
  }
  @MainActor func checkShortcutSettings() async throws {
    let open = ShortcutAction.open
    let next = ShortcutAction.next
    guard let view = m.panel.contentView,
      let openControl = shortcutControl(open, in: view),
      let nextControl = shortcutControl(next, in: view),
      let openButton = openControl.subviews.first as? NSButton,
      let clearButton = openControl.subviews.last as? NSButton,
      let nextButton = nextControl.subviews.first as? NSButton
    else { throw Failure("missing shortcut controls") }
    try require(
      openControl.bounds.size == CGSize(width: 120, height: 26)
        && !clearButton.isHidden && openButton.title == m.shortcut(open)?.display,
      "shortcut control bounds and initial value")
    let original = m.shortcut(open)
    defer {
      open.save(original, in: m.prefs)
      m.cancelShortcutRecording()
      m.applySettings()
    }
    func send(_ code: Int, _ modifiers: NSEvent.ModifierFlags, type: NSEvent.EventType = .keyDown)
      throws
    {
      m.panel.sendEvent(try shortcutKeyEvent(code, modifiers, window: m.panel, type: type))
    }
    openButton.performClick(nil)
    try require(m.shortcutRecording?.action == open, "click begins shortcut recording")
    try send(55, [.command], type: .flagsChanged)
    try await Task.sleep(nanoseconds: 130_000_000)
    try require(
      openButton.title == "⌘ …" && m.shortcut(open) == original, "visible modifier feedback")
    shot("settings-shortcut-recording")
    try send(53, [])
    try require(
      m.shortcutRecording == nil && m.shortcut(open) == original && m.settings,
      "Escape cancels without closing settings")
    openButton.performClick(nil)
    nextButton.performClick(nil)
    try require(
      m.shortcutRecording?.action == next && m.shortcut(open) == original, "switch recorder")
    m.panel.makeFirstResponder(nil)
    try require(m.shortcutRecording == nil, "focus loss cancels recording")
    openButton.performClick(nil)
    guard let outside = NSEvent.mouseEvent(
      with: .rightMouseDown, location: NSPoint(x: 2, y: 2), modifierFlags: [], timestamp: 0,
      windowNumber: m.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
    else { throw Failure("missing outside click event") }
    m.panel.sendEvent(outside)
    try require(m.shortcutRecording == nil && m.shortcut(open) == original, "outside click cancels recording")
    openButton.performClick(nil)
    m.panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    try require(m.shortcutRecording == nil && m.shortcut(open) == original, "window blur cancels recording")
    openButton.performClick(nil)
    try send(123, .command)
    try await Task.sleep(nanoseconds: 130_000_000)
    try require(
      openButton.title == "⌘←"
        && delegate.statusMenu.items.contains(where: { $0.title == "打开轻贴     ⌘←" }),
      "recorded arrow key updates control and menu")
    clearButton.performClick(nil)
    try await Task.sleep(nanoseconds: 130_000_000)
    try require(
      openButton.title == "未设置" && clearButton.isHidden && m.shortcut(open) == nil
        && delegate.statusMenu.item(withTitle: "打开轻贴") != nil,
      "clear preserves open menu action")
    shot("settings-shortcut-cleared")
    print("PASS shortcut settings click / modifiers / Escape / focus loss / update and clear")
  }
  func sourceButton(in view: NSView) -> SourceFilterButton? {
    if let button = view as? SourceFilterButton { return button }
    return view.subviews.lazy.compactMap(sourceButton).first
  }
  func checkTabTargets() throws {
    guard let view = m.panel.contentView else {
      throw Failure("missing private tab")
    }
    let buttons = tabButtons(view)
    try require(buttons.count >= 7, "tab count")
    for button in buttons {
      let size = button.bounds.size
      try require(size.width > 30 && size.height > 20, "tab area")
      for point in [
        NSPoint(x: 2, y: 2), NSPoint(x: size.width - 2, y: size.height - 2),
        NSPoint(x: size.width / 2, y: size.height / 2),
      ] {
        let testPoint = button.convert(point, to: view.superview)
        guard view.hitTest(testPoint) === button else {
          print("hit", String(describing: view.hitTest(testPoint)), testPoint, size)
          throw Failure("tab padded hit")
        }
      }
    }
    print("PASS full tab hit areas", buttons.count)
    try checkHover(expected: false)
  }
  @MainActor func hoverScreenshot(_ name: String) async throws {
    guard let view = m.panel.contentView,
      let hover = NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
        userData: nil)
    else { throw Failure("tab hover test") }
    let buttons = tabButtons(view)
    for button in buttons {
      button.mouseEntered(with: hover)
      try require(button.hovered, "tab hover on")
      button.mouseExited(with: hover)
      try require(!button.hovered, "tab hover off")
    }
    guard let favorite = buttons.first(where: { $0.accessibilityLabel() == "收藏" }) else {
      throw Failure("favorite tab")
    }
    favorite.mouseEntered(with: hover)
    try await Task.sleep(nanoseconds: 180_000_000)
    shot(name)
    favorite.mouseExited(with: hover)
    try await Task.sleep(nanoseconds: 150_000_000)
    print("PASS hover enter/exit", buttons.count, name)
  }
  func checkHover(expected: Bool) throws {
    guard let tab = m.privateTabButton,
      let hover = NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
        userData: nil)
    else { throw Failure("hover event") }
    m.hidePrivateTip()
    tab.mouseEntered(with: hover)
    try require(m.tipVisible == expected, "hover")
    tab.mouseExited(with: hover)
    try require(!m.tipVisible, "hover exit")
  }
  let count = m.clip.board.changeCount
  m.panel.appearance = NSAppearance(named: .aqua)
  let start = CFAbsoluteTimeGetCurrent()
  guard delegate.item.menu == nil, delegate.statusMenu.items.contains(where: { $0.title == "设置…" }),
    let button = delegate.item.button
  else { exit(10) }
  button.performClick(nil)
  guard m.panel.isVisible else { exit(11) }
  print("PASS status button opens panel and retains menu")
  func measureFirst() {
    if m.scroll?.documentView?.subviews.isEmpty == false {
      print(
        "cold first cells ms", String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - start) * 1000))
    } else if CFAbsoluteTimeGetCurrent() - start < 2 {
      after(0.002) { measureFirst() }
    }
  }
  measureFirst()
  func cycles(_ n: Int, _ times: [Double]) {
    if n == 0 {
      stats("warm first cells", times)
      print("PASS layouts / locate / escape / unchanged board")
      Task { @MainActor in
        do {
          try await checkDelete()
          try await checkSensitivePreview()
          try await checkImageGrid()
          try await checkVideoPreview()
          try await checkSearchAndFilters()
          try await checkClipboardSourceUI()
          try await readmeSearchScreenshot()
          app.terminate(nil)
        } catch {
          print("FAIL interaction", error.localizedDescription)
          exit(16)
        }
      }
      return
    }
    let began = CFAbsoluteTimeGetCurrent()
    m.show()
    func ready() {
      guard CFAbsoluteTimeGetCurrent() - began < 3 else { exit(8) }
      if m.items.count == 10 && m.scroll?.documentView?.subviews.isEmpty == false {
        let elapsed = (CFAbsoluteTimeGetCurrent() - began) * 1000
        after(0.05) {
          m.close()
          after(0.05) { cycles(n - 1, times + [elapsed]) }
        }
      } else {
        after(0.002) { ready() }
      }
    }
    ready()
  }
  @MainActor func checkSelection() throws {
    guard let deck = m.scroll as? DeckScroll, let host = deck.cells[1] else {
      throw Failure("missing cell")
    }
    func click(_ flags: NSEvent.ModifierFlags = [], count: Int = 1) {
      let point = host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: nil)
      let event = NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: flags,
        timestamp: 0, windowNumber: m.panel.windowNumber, context: nil, eventNumber: 1,
        clickCount: count, pressure: 1)!
      m.panel.selectOnPress(event)
    }
    func command(_ held: Bool) {
      let event = NSEvent.keyEvent(
        with: .flagsChanged, location: .zero, modifierFlags: held ? .command : [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: 55)!
      m.panel.sendEvent(event)
    }
    let original = m.selected
    command(true)
    try require(host.rootView.shortcutEmphasized && m.selected == original, "Command emphasizes shortcuts")
    command(false)
    try require(!host.rootView.shortcutEmphasized, "releasing Command dims shortcuts")
    command(true)
    m.panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
    try require(!host.rootView.shortcutEmphasized, "resigning key dims shortcuts")
    command(true)
    m.panel.present(m.list)
    try require(!m.panel.commandHeld, "presenting again resets Command hints")
    click(.control)
    try require(m.selected == original, "control click")
    let start = CFAbsoluteTimeGetCurrent()
    click()
    let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
    try require(m.current == m.items[1] && host.rootView.selected, "immediate press selection")
    m.select(m.items[0])
    click(.command)
    try require(m.selected.count == 2, "command click")
    try require(
      deck.cells[0]?.rootView.selectionOrder == 1 && host.rootView.selectionOrder == 2
        && m.chosen.map(\.id) == [m.items[0].id, m.items[1].id], "multi-selection order badges")
    click(.command, count: 2)
    try require(m.selected.count == 2, "second mouse-down ignored")
    m.select(m.items[0])
    click(.shift)
    try require(m.selected.count == 2, "shift click")
    m.select(m.items[0])
    deck.render()
    try require(deck.cells[0]?.rootView.selectionOrder == nil, "single selection hides numbering")
    print("PASS", deck.vertical ? "list" : "card", "mouse-down selection ms", elapsed)
  }
  @MainActor func checkDelete() async throws {
    func press(_ repeated: Bool = false) {
      let key = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, characters: "\u{7f}",
        charactersIgnoringModifiers: "\u{7f}", isARepeat: repeated, keyCode: 51)!
      m.panel.sendEvent(key)
    }
    m.show()
    try await Task.sleep(nanoseconds: 200_000_000)
    guard m.items.count == 10 else { throw Failure("no test data") }
    try checkSelection()
    try await hoverScreenshot("hover-dark")
    let a = m.items[2]
    let b = m.items[3]
    let c = m.items[4]
    m.searchClicked = true
    press()
    try await Task.sleep(nanoseconds: 120_000_000)
    try require(m.items.count == 10, "Backspace while editing")
    m.select(a)
    press(true)
    try await Task.sleep(nanoseconds: 120_000_000)
    try require(m.items.count == 10, "repeat suppressed")
    press()
    for _ in 0..<100 where m.items.count != 9 || m.loading {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(
      m.items.count == 9 && m.current == b && !m.items.contains(a),
      "single selection, select neighbor")
    m.layout()
    m.select(c, flags: .command)
    press()
    for _ in 0..<100 where m.items.count != 7 || m.loading {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(
      m.items.count == 7 && !m.items.contains(b) && !m.items.contains(c)
        && m.clip.board.changeCount == count, "multiple selection")
    print("PASS Backspace single / multiple / repeat suppression / selection after delete")
    let item = m.items[0]
    m.doubleClick(item)
    try await Task.sleep(nanoseconds: 280_000_000)
    let textView = NSTextView()
    textView.string = "甲乙"
    textView.setSelectedRange(NSRange(location: 1, length: 0))
    try require(
      !m.panel.isVisible && textView.readSelection(from: m.clip.board)
        && textView.string == "甲" + item.preview + "乙", "paste at caret on isolated board")
    print(
      "PASS double-click action / local NSTextView insertion at caret (isolated, no synthetic system keys)"
    )
    m.close()
  }
  @MainActor func checkSensitivePreview() async throws {
    let original =
      "https://studio.invalid/" + String(repeating: "news/", count: 140) + "?token=secret#private"
    let entry = try await withCheckedThrowingContinuation {
      (result: CheckedContinuation<Entry, Error>) in
      m.perform {
        result.resume(with: Result { try m.db.save(Payload(text: original), info: Entry()) })
      }
    }
    let before = PreviewFixture.observed.count
    m.autoPreview = false
    m.show()
    try await Task.sleep(nanoseconds: 250_000_000)
    try require(
      m.current == entry && PreviewFixture.observed.count == before && m.links.states.isEmpty,
      "auto preview disabled")
    m.close()
    m.autoPreview = true
    m.show()
    for _ in 0..<100 where m.links.states[entry.id] != .ready {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    let requests = Array(PreviewFixture.observed.dropFirst(before))
    try require(
      requests == ["https://studio.invalid/", "https://studio.invalid/brand.png"],
      "sanitized homepage requests")
    let ok = try await withCheckedThrowingContinuation {
      (result: CheckedContinuation<Bool, Error>) in
      m.perform {
        result.resume(
          with: Result {
            let art = try m.db.linkArt(entry.id)
            return try m.db.payload(entry).text == original && art?.title == "Studio 首页"
              && art?.siteOnly == true
          })
      }
    }
    try require(ok, "preserved complete original")
    m.close()
    m.show()
    try await Task.sleep(nanoseconds: 250_000_000)
    try require(PreviewFixture.observed.count == before + requests.count, "cached after reopen")
    m.close()
    print(
      "PASS preview opt-out / sensitive homepage only / long original preserved / cached reopen")
  }
  @MainActor func checkVideoPreview() async throws {
    let original = "https://www.bilibili.com/video/BV1xx411c7mD/?trackid=abc&spm_id_from=3#t=20"
    let entry = try await withCheckedThrowingContinuation {
      (result: CheckedContinuation<Entry, Error>) in
      m.perform {
        result.resume(
          with: Result {
            let entry = try m.db.save(Payload(text: original), info: Entry())
            try m.db.cacheLink(
              LinkArtwork(title: "", siteOnly: true, cover: nil, icon: nil), for: entry)
            return entry
          })
      }
    }
    let before = PreviewFixture.observed.count
    m.show()
    for _ in 0..<100 where m.links.states[entry.id] != .ready {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(
      Array(PreviewFixture.observed.dropFirst(before)) == [
        "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD",
        "https://i0.hdslb.com/mock/cover.png",
      ], "only video id and cover requested")
    func cached() async throws -> LinkArtwork? {
      let policy = m.previewPolicy
      return try await withCheckedThrowingContinuation { result in
        m.perform {
          result.resume(
            with: Result {
              try require(m.db.payload(entry).text == original, "preserved share URL")
              return try m.db.cachedPreview(entry, policy: policy)
            })
        }
      }
    }
    let art = try await cached()
    try require(
      art?.title == "从零开始绘制一幅风景插画" && art?.cover != nil
        && art?.videoDetails == "哔哩哔哩 · 画室 · 12:34", "video details")
    try await Task.sleep(nanoseconds: 220_000_000)
    shot("video-preview")
    m.layout()
    try await Task.sleep(nanoseconds: 300_000_000)
    shot("video-card")
    m.close()
    let originalPolicy = m.previewPolicy
    defer { m.previewPolicy = originalPolicy }
    m.previewPolicy.keywords.append("trackid")
    let filtered = try await cached()
    try require(filtered == nil, "custom rule overrides cached page")
    m.previewPolicy.parseAll = true
    let unfiltered = try await cached()
    try require(unfiltered != nil, "all links mode")
    m.previewPolicy.parseAll = false
    m.previewPolicy.keywords.removeAll { $0 == "trackid" }
    try require(m.previewPolicy == originalPolicy, "remove custom parameter")
    print("PASS cached homepage upgraded / video details / custom rules / all links")
  }

  @MainActor func checkImageGrid() async throws {
    let countAfterDelete = m.clip.board.changeCount
    func png(_ width: Int, _ height: Int, transparent: Bool) throws -> Data {
      guard
        let ctx = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw Failure("sample bitmap") }
      let w = CGFloat(width)
      let h = CGFloat(height)
      ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
      if transparent {
        ctx.setFillColor(red: 0.35, green: 0.27, blue: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: w * 0.10, y: h * 0.27, width: w * 0.54, height: h * 0.54))
        ctx.setFillColor(red: 0.08, green: 0.64, blue: 0.97, alpha: 0.56)
        ctx.fillEllipse(in: CGRect(x: w * 0.36, y: h * 0.27, width: w * 0.54, height: h * 0.54))
      } else {
        ctx.setFillColor(red: 0.63, green: 0.78, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let d = min(w, h) * 0.40
        ctx.setFillColor(red: 1, green: 0.72, blue: 0.35, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: w * 0.48 - d / 2, y: h * 0.62 - d / 2, width: d, height: d))
        for i in 0..<3 {
          ctx.setFillColor(
            red: 0.34 - Double(i) * 0.07, green: 0.53 - Double(i) * 0.10,
            blue: 0.92 - Double(i) * 0.09, alpha: 1)
          ctx.fillEllipse(
            in: CGRect(
              x: i == 1 ? -0.1 * w : -w, y: -h * (0.46 + Double(i) * 0.13), width: 2 * w, height: h)
          )
        }
      }
      guard let image = ctx.makeImage(),
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      else { throw Failure("sample PNG") }
      return data
    }
    let wide = try png(1100, 496, transparent: false)
    let tall = try png(360, 720, transparent: false)
    let alpha = try png(800, 800, transparent: true)
    let file = m.temp.appendingPathComponent("透明图.png")
    try alpha.write(to: file)
    let entries = try await withCheckedThrowingContinuation {
      (result: CheckedContinuation<[Entry], Error>) in
      m.perform {
        result.resume(
          with: Result {
            try [
              Payload(files: [FileRef(file)]), Payload(image: tall), Payload(image: alpha),
              Payload(image: wide),
            ].map { try m.db.save($0, info: Entry()) }
          })
      }
    }
    m.panel.appearance = NSAppearance(named: .aqua)
    m.show()
    if m.list { m.layout() }
    for _ in 0..<80
    where entries.contains(where: { m.cache.object(forKey: $0.hash as NSString) == nil }) {
      try await Task.sleep(nanoseconds: 25_000_000)
    }
    let labels = entries.map { m.cache.object(forKey: $0.hash as NSString)?.dimensions }
    try require(
      labels == ["800 × 800", "360 × 720", "800 × 800", "1100 × 496"],
      "original dimensions: \(labels)")
    try await Task.sleep(nanoseconds: 220_000_000)
    shot("image-cards")
    try await checkImageHover(entries[2])
    m.select(entries[2])
    m.panel.appearance = NSAppearance(named: .darkAqua)
    m.layout()
    try await Task.sleep(nanoseconds: 280_000_000)
    shot("image-list")
    m.showPreview(entries[2])
    try await Task.sleep(nanoseconds: 240_000_000)
    try require(m.preview == entries[2] && m.quickURL == nil, "image space preview")
    shot("image-space")
    m.escape()
    m.showPreview(entries[0])
    try await Task.sleep(nanoseconds: 180_000_000)
    try require(m.preview == entries[0] && m.quickURL == nil, "image file preview")
    let unchanged = try await withCheckedThrowingContinuation {
      (result: CheckedContinuation<Bool, Error>) in
      m.perform { result.resume(with: Result { try m.db.payload(entries[2]).image == alpha }) }
    }
    try require(unchanged && m.clip.board.changeCount == countAfterDelete, "source intact")
    m.close()
    print("PASS image previews / original pixel sizes / alpha / file / unchanged payload")
  }

  @MainActor func checkImageHover(_ entry: Entry) async throws {
    guard let asset = m.cache.object(forKey: entry.hash as NSString) else {
      throw Failure("missing hover thumbnail")
    }
    let owner = ObjectIdentifier(m)
    let selected = m.selected
    func enter() { m.panel.beginImageHover(entry, owner: owner) { asset.image } }

    enter()
    try await Task.sleep(nanoseconds: 200_000_000)
    try require(m.panel.imageHoverWindow?.isVisible != true, "hover delay")
    m.panel.dismissImageHover(owner: owner)
    try await Task.sleep(nanoseconds: 350_000_000)
    try require(m.panel.imageHoverWindow?.isVisible != true, "leaving before the delay cancels")

    enter()
    try await Task.sleep(nanoseconds: 575_000_000)
    guard let window = m.panel.imageHoverWindow, let view = window.contentView as? NSImageView
    else { throw Failure("hover window missing") }
    try require(
      window.isVisible && view.image === asset.image && window.frame.width > 212
        && !window.isKeyWindow && window.ignoresMouseEvents && m.selected == selected,
      "hover reuses the thumbnail without selecting or activating")
    shot("image-hover", window: window)
    m.panel.dismissImageHover(owner: owner)
    try require(!window.isVisible && view.image == nil, "pointer exit clears the hover image")

    enter()
    try await Task.sleep(nanoseconds: 575_000_000)
    m.scroll?.contentView.scroll(to: NSPoint(x: 14, y: 0))
    try await Task.sleep(nanoseconds: 40_000_000)
    try require(!window.isVisible && view.image == nil, "scroll clears the hover image")
    print("PASS delayed, mouse-transparent thumbnail hover and immediate cleanup")
  }
  func pressLocate() {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: m.panel.windowNumber, context: nil, characters: "g",
      charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5)!
    m.panel.sendEvent(event)
  }
  @MainActor func checkSearchAndFilters() async throws {
    func settled() async throws {
      for _ in 0..<80 where m.loading { try await Task.sleep(nanoseconds: 20_000_000) }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    let seed: [(String, String, String, String)] = [
      ("进度 Needle 交接", "备忘录", "com.apple.Notes", "项目记录"),
      (String(repeating: "上文\n", count: 235) + "参考 NeEdLe 条目", "备忘录", "com.apple.Notes", "长文"),
      ("// Swift\n" + String(repeating: "// 注释\n", count: 140) + "let value = \"NEEDLE\"", "终端", "com.apple.Terminal", "长代码"),
    ]
    try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
      m.perform {
        result.resume(with: Result {
          for (text, source, bundle, title) in seed {
            try m.db.save(Payload(text: text), info: Entry(source: source, bundle: bundle, title: title))
          }
        })
      }
    }
    let boardCount = m.clip.board.changeCount
    m.panel.appearance = NSAppearance(named: .aqua)
    m.show()
    if m.list { m.layout() }
    m.apply(Filter(query: "needle"))
    try await settled()
    try require(
      m.items.count == 3 && m.searchDisplay.excerpts.count == 2, "search excerpts arrive with results")
    m.select(m.items[0])
    m.select(m.items[1], flags: .command)
    try await settled()
    shot("search-multiselect")
    m.panel.appearance = NSAppearance(named: .darkAqua)
    m.layout()
    try await settled()
    shot("search-list-highlight")
    m.layout()
    try await settled()

    guard let deck = m.scroll as? DeckScroll, let host = deck.cells[0],
      let button = sourceButton(in: host), let root = m.panel.contentView
    else { throw Failure("missing source filter button") }
    let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: root.superview)
    try require(root.hitTest(point) === button, "source icon owns its hit area")
    button.performClick(nil)
    button.performClick(nil)
    try await settled()
    try require(
      m.filter.query == "needle" && m.filter.source == host.rootView.e.source
        && m.items.allSatisfy { $0.source == m.filter.source } && m.clip.board.changeCount == boardCount,
      "source double-click preserves search without pasting")
    var frame = m.panel.frame
    frame.size.width = 720
    m.panel.setFrame(frame, display: true)
    m.filter.kind = m.current?.kind
    m.reload()
    try await settled()
    shot("search-filter-chips")

    let oldFilter = m.filter
    let oldExcerpts = m.searchDisplay.excerpts
    pressLocate()
    try await settled()
    guard let anchor = m.anchor, let other = m.items.first(where: { $0.source != anchor.source })
    else { throw Failure("missing located entry and neighbouring source") }
    m.filterSource(other)
    try await settled()
    try require(m.current?.source == other.source && !m.selected.contains(anchor.id), "visible selection after filtering location")
    m.escape()
    try require(
      m.filter == oldFilter && m.searchDisplay.excerpts == oldExcerpts && m.clip.board.changeCount == boardCount,
      "return to previous filters and search excerpts")
    m.close()
    print("PASS search highlights / multi-selection / source icon / filter chips / location / unchanged clipboard")
  }
  @MainActor func checkClipboardSourceUI() async throws {
    let query = "通用剪贴板样例"
    let board = m.clip.board
    func copy(_ text: String, remote: Bool) throws {
      let item = NSPasteboardItem()
      item.setString(text, forType: .string)
      if remote { item.setString("1", forType: Clipboard.remoteType) }
      board.clearContents()
      try require(board.writeObjects([item]), "clipboard source UI fixture")
      m.poll()
    }
    try require(m.clip.recordsRemote, "remote clipboard records by default")
    m.setRecordsRemoteClipboard(false)
    try require(!m.clip.recordsRemote, "remote clipboard setting applies immediately")
    m.applySettings()
    try require(!m.clip.recordsRemote, "remote clipboard setting persists")
    try copy(query + "已忽略", remote: true)
    try copy(query + "本地记录", remote: false)
    m.setRecordsRemoteClipboard(true)
    try copy(query + "接收自另一台设备", remote: true)
    try m.io.sync {
      let rows = try m.db.find(Filter(query: query))
      try require(
        rows.count == 2 && rows.contains { $0.displaySource == EntrySource.unknown }
          && rows.contains { $0.isRemoteClipboard && $0.device == m.db.device && !$0.shared },
        "poll stores enabled remote and local copies only")
      try m.db.save(
        Payload(text: query + "旧记录"),
        info: Entry(source: EntrySource.loginWindow, bundle: EntrySource.loginWindowBundle))
    }

    m.panel.appearance = NSAppearance(named: .aqua)
    m.show()
    if m.list { m.layout() }
    m.apply(Filter(query: query))
    for _ in 0..<80 where m.loading { try await Task.sleep(nanoseconds: 20_000_000) }
    try await Task.sleep(nanoseconds: 100_000_000)
    try require(
      m.items.count == 3 && m.sources.contains(EntrySource.remote)
        && m.sources.contains(EntrySource.unknown) && !m.sources.contains(EntrySource.loginWindow),
      "source menu groups legacy loginwindow under unknown")
    guard let deck = m.scroll as? DeckScroll,
      let remote = deck.cells.values.first(where: { $0.rootView.e.isRemoteClipboard }),
      let legacy = deck.cells.values.first(where: { $0.rootView.e.source == EntrySource.loginWindow }),
      let remoteButton = sourceButton(in: remote), let legacyButton = sourceButton(in: legacy)
    else { throw Failure("missing remote or legacy source button") }
    try require(
      remoteButton.toolTip == "按来源筛选：\(EntrySource.remote)"
        && legacyButton.toolTip == "按来源筛选：\(EntrySource.unknown)",
      "source icons expose the same labels as the menu")
    shot("remote-clipboard")
    remoteButton.performClick(nil)
    for _ in 0..<80 where m.loading { try await Task.sleep(nanoseconds: 20_000_000) }
    try require(
      m.filter.query == query && m.filter.source == EntrySource.remote
        && m.items.count == 1 && m.items.first?.isRemoteClipboard == true,
      "remote source button filters the visible results")
    m.close()
    print("PASS remote clipboard setting / poll / source icon tooltip and filtering")
  }
  @MainActor func readmeSearchScreenshot() async throws {
    let examples = [
      ("湖滨半日行程：从龙翔桥出发，沿西湖散步", "备忘录", "com.apple.Notes"),
      ("酒店确认：杭州湖滨，周六 14:00 后办理入住", "邮件", "com.apple.mail"),
      ("周六 17:30 湖滨银泰见，地铁龙翔桥站出来", "信息", "com.apple.MobileSMS"),
    ]
    let now = Date()
    try m.io.sync {
      for (index, (text, source, bundle)) in examples.enumerated() {
        try m.db.save(
          Payload(text: text),
          info: Entry(source: source, bundle: bundle, time: now.addingTimeInterval(-Double(index + 1) * 60)))
      }
    }
    let boardCount = m.clip.board.changeCount
    m.panel.appearance = NSAppearance(named: .darkAqua)
    m.show()
    if !m.list { m.layout() }
    m.apply(Filter(query: "湖滨"))
    for _ in 0..<80 where m.loading { try await Task.sleep(nanoseconds: 20_000_000) }
    try await Task.sleep(nanoseconds: 100_000_000)
    let rows = m.items
    try require(rows.map(\.preview) == examples.map { $0.0 }, "README search fixtures appear first")
    m.select(rows[0])
    m.select(rows[1], flags: .command)
    var frame = m.panel.frame
    frame.size.height = Panel.minimumSize.height
    m.panel.setFrame(frame, display: true)
    try await Task.sleep(nanoseconds: 100_000_000)
    try require(
      m.selected == rows.prefix(2).map(\.id) && m.clip.board.changeCount == boardCount,
      "README screenshot selection and untouched clipboard")
    shot("readme-search")
    m.close()
  }
  func journey(_ list: Bool, _ done: @escaping () -> Void) {
    m.apply(Filter(query: "AA123"))
    after(0.35) {
      guard m.items.count == 2 else { exit(3) }
      let hit = m.items[1]
      let key = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: m.panel.windowNumber, context: nil, characters: "",
        charactersIgnoringModifiers: "", isARepeat: false, keyCode: list ? 125 : 124)!
      m.panel.sendEvent(key)
      guard m.current == hit else { exit(6) }
      pressLocate()
      after(0.45) {
        guard m.items.count == 10, m.current == hit, m.items[7].preview == "Q8WK2P" else { exit(4) }
        shot(list ? "list-locate" : "cards-locate")
        let escape = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: m.panel.windowNumber, context: nil, characters: "",
          charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!
        m.panel.sendEvent(escape)
        after(0.25) {
          guard m.items.count == 2, m.current == hit, m.filter.query == "AA123",
            m.clip.board.changeCount == count
          else { exit(5) }
          done()
        }
      }
    }
  }
  @MainActor func checkCardSizes() async throws {
    let cases: [(CardSize, NSSize)] = [
      (.small, NSSize(width: 176, height: 220)),
      (.medium, NSSize(width: 212, height: 266)),
      (.large, NSSize(width: 256, height: 320)),
    ]
    func checkCells(_ size: NSSize) throws {
      guard let deck = m.scroll as? DeckScroll, let first = deck.cells[0],
        let second = deck.cells[1]
      else { throw Failure("missing cards") }
      try require(
        first.frame.size == size && second.frame.minX - first.frame.maxX == 14,
        "card size \(size), measured \(first.frame.size), gap 14 pt")
    }

    try require(m.cardSize == .medium, "medium by default")
    for (preset, size) in cases {
      m.openSettings()
      m.cardSize = preset
      m.escape()
      try await Task.sleep(nanoseconds: 140_000_000)
      try checkCells(size)
      try require(
        m.panel.frame.height == size.height + 88
          && m.prefs.string(forKey: "cardPreset") == preset.rawValue,
        "\(preset.rawValue) window size and persistence")
      shot("cards-\(preset.rawValue)")
    }

    m.prefs.set("{900, 440}", forKey: "cardSize")
    try require(m.panel.size(forList: false) == NSSize(width: 900, height: 448), "legacy card size")
    m.prefs.removeObject(forKey: "cardSize")
    var resized = m.panel.frame
    resized.size = NSSize(width: 760, height: 432)
    m.panel.setFrame(resized, display: true)
    m.panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
    m.openSettings()
    m.cardSize = .medium
    m.escape()
    try await Task.sleep(nanoseconds: 140_000_000)
    try require(m.panel.frame.size == NSSize(width: 760, height: 378), "retained custom card size")
    try checkCells(cases[1].1)

    m.locate(m.items[0])
    try await Task.sleep(nanoseconds: 180_000_000)
    try require(m.panel.frame.height == 406, "location row fits with exact-size cards")
    try checkCells(cases[1].1)
    m.escape()
    try require(m.panel.frame.height == 378, "return from location restores height")

    m.layout()
    try await Task.sleep(nanoseconds: 140_000_000)
    guard let deck = m.scroll as? DeckScroll, let first = deck.cells[0], let second = deck.cells[1]
    else { throw Failure("missing list rows") }
    try require(
      m.panel.frame.height == 484 && first.frame.height == 63
        && second.frame.minY - first.frame.minY == 69,
      "list height and row spacing")
    m.prefs.removeObject(forKey: "cardPanelSize")
    m.layout()
    print("PASS card presets 176×220 / 212×266 / 256×320, spacing, persisted resize / location / list")
  }
  after(0.8) {
    shot("cards")
    Task { @MainActor in
      do {
        try checkTabTargets()
        try checkSelection()
        try await checkCardSizes()
        guard let e = m.items.first(where: { $0.kind == .link }) else {
          throw Failure("no sample link")
        }
        for _ in 0..<100 where m.links.states[e.id] != .ready {
          try await Task.sleep(nanoseconds: 20_000_000)
        }
        let art = try await withCheckedThrowingContinuation {
          (result: CheckedContinuation<LinkArtwork?, Error>) in
          m.perform { result.resume(with: Result { try m.db.linkArt(e.id) }) }
        }
        try require(
          m.links.states[e.id] == .ready && art?.title == "Studio · 设计周刊"
            && art?.icon != nil && art?.cover != nil, "automatic preview without confirmation")
        print("PASS automatic card preview via offline fixture")
        try await Task.sleep(nanoseconds: 250_000_000)
        shot("link-preview")
        try await hoverScreenshot("hover-light")
        m.showPreview(e)
        try await Task.sleep(nanoseconds: 250_000_000)
        guard m.preview == e && m.largeText == e.preview else { exit(13) }
        pressLocate()
        try require(m.preview == e && m.anchor == nil, "locate shortcut respects preview")
        shot("link-space")
        m.escape()
        print("PASS offline HTML / title / icon / cover / space preview")
        try await checkPrivateUI()
        try checkHistorySettings()
        try await checkTagMenu()
        runJourneys()
      } catch {
        print("FAIL preview", error.localizedDescription)
        exit(12)
      }
    }
  }
  @MainActor func checkPrivateUI() async throws {
    try require(
      m.privateUnlockChoice == .fiveMinutes && !m.privateUnlocked && m.privateTabHelp == nil,
      "private defaults")
    m.prefs.set(17, forKey: "privateMinutes")
    try require(m.privateUnlockChoice == .custom && m.privateCustomMinutes == 17, "legacy duration")
    m.setPrivateUnlockChoice(.fiveMinutes)
    m.apply(Filter(privateOnly: true))
    try require(!m.filter.privateOnly, "private filter needs authentication")
    m.simulatePrivateAccess()
    let start = m.privateUnlockStart
    try await Task.sleep(nanoseconds: 250_000_000)
    try require(
      m.current == privateItem && m.onPrivateTab && m.privateTabHelp == "再次点击上锁", "private tooltip")
    try require(m.tipVisible, "visible tooltip")
    shot("private-tab")
    try checkHover(expected: true)
    m.apply(Filter(favorites: true))
    try require(
      m.privateUnlocked && m.privateTabHelp == nil && !m.tipVisible && m.items.isEmpty
        && m.tags.isEmpty,
      "switch out hides private UI")
    try checkHover(expected: false)
    m.privateTabButton?.performClick(nil)
    try require(
      m.onPrivateTab && m.privateUnlockStart == start, "first click enters without renewing")
    m.close()
    m.show()
    try require(m.privateUnlocked && !m.filter.privateOnly, "reopen without new authentication")
    m.selectPrivateTab()
    try require(m.onPrivateTab && m.privateUnlockStart == start, "reopen private tab")
    m.apply(Filter(tag: "仅自己", privateOnly: true))
    m.selectPrivateTab()
    try require(m.onPrivateTab && m.privateUnlocked, "private tag requires first click to enter")
    m.privateTabButton?.performClick(nil)
    try require(
      !m.privateUnlocked && !m.filter.privateOnly && !m.canAccess(privateItem), "manual relock")
    m.simulatePrivateAccess(elapsed: 90)
    m.setPrivateUnlockChoice(.custom, customMinutes: 1)
    try require(
      !m.privateUnlocked && m.privateUnlockStart == nil && m.privateCustomMinutes == 1,
      "shorter preference locks immediately")
    m.setPrivateUnlockChoice(.custom, customMinutes: Int.max)
    try require(m.privateCustomMinutes == 1, "custom duration rejects overflow")
    m.setPrivateUnlockChoice(.fiveMinutes)
    m.simulatePrivateAccess(elapsed: 299)
    m.locate(privateItem)
    m.showPreview(privateItem)
    try await Task.sleep(nanoseconds: 250_000_000)
    try require(m.preview == privateItem && m.back != nil, "private preview before timeout")
    try await Task.sleep(nanoseconds: 1_100_000_000)
    try require(
      m.privateUnlockStart == nil && !m.filter.privateOnly && m.back == nil && m.anchor == nil
        && m.largeText.isEmpty && m.preview == nil && !m.items.contains(privateItem)
        && !m.tags.contains("仅自己"), "timeout clears private UI")
    m.simulatePrivateAccess(elapsed: 299.5)
    m.apply(Filter(query: "AA123"))
    for _ in 0..<100 where m.privateUnlockStart != nil || m.loading {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(
      m.privateUnlockStart == nil && m.filter.query == "AA123" && m.items.count == 2,
      "expiry preserves public results")
    m.simulatePrivateAccess(elapsed: 299.8)
    usleep(250_000)
    try require(m.privateUnlockStart != nil && !m.privateUnlocked, "expired while timer is pending")
    m.setPrivateUnlockChoice(.session)
    try require(!m.privateUnlocked && m.privateUnlockStart == nil, "expired unlock cannot be extended")
    m.simulatePrivateAccess(elapsed: 86400)
    try require(m.privateUnlocked && m.onPrivateTab, "session unlock has no timer expiry")
    delegate.secure()
    try require(
      !m.privateUnlocked && !m.panel.isVisible && m.clip.board.changeCount == count,
      "sleep clears private access")
    m.setPrivateUnlockChoice(.fiveMinutes)
    m.show()
    print(
      "PASS timed private access / tooltip states / tab switching / reopen / manual lock / settings / timeout / lock screen"
    )
  }

  func checkHistorySettings() throws {
    let legacyIDs: Set<String> = ["com.apple.Safari", "local.hypaste.uninstalled", "com.apple.finder"]
    m.prefs.set("com.apple.Safari, local.hypaste.uninstalled，com.apple.finder", forKey: "excluded")
    m.applySettings()
    try require(m.clip.excluded == legacyIDs, "load legacy application exclusions")
    m.setExcluded(m.clip.excluded.union(["com.apple.TextEdit"]))
    m.exclude("com.apple.Preview")
    m.setExcluded(m.clip.excluded.subtracting(["com.apple.finder"]))
    m.applySettings()
    try require(
      m.clip.excluded == legacyIDs.subtracting(["com.apple.finder"])
        .union(["com.apple.TextEdit", "com.apple.Preview"]),
      "add, remove, and right-click exclude retain uninstalled IDs")
    m.setExcluded([])
    m.hint = ""

    m.pause(5)
    try require(m.clip.paused && m.suspended != nil, "pause recording")
    m.suspended = Date(timeIntervalSinceNow: -1)
    m.poll()
    try require(!m.clip.paused && m.suspended == nil, "resume automatically")
    m.pause(30)
    m.pause(0)
    try require(!m.clip.paused && m.suspended == nil, "resume manually")

    m.prefs.set(0, forKey: "days")
    m.prefs.set(Int.max, forKey: "mb")
    try require(
      m.historyLimit("days", in: Controller.retentionDaysRange) == 1
        && m.historyLimit("mb", in: Controller.storageMBRange) == 100_000,
      "bound legacy history limits")
    m.prefs.removeObject(forKey: "days")
    m.prefs.removeObject(forKey: "mb")
    print("PASS legacy and new exclusion actions / pause and resume / retention limits")
  }

  @MainActor func checkTagMenu() async throws {
    func travelTab() -> TabButton? {
      guard m.canManageTag(CustomTag(name: "旅行", locked: false)), let view = m.panel.contentView else {
        return nil
      }
      return tabButtons(view).first { $0.customTag?.name == "旅行" && $0.customTag?.locked == false }
    }
    for _ in 0..<50 where travelTab() == nil {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    guard let button = travelTab() else { throw Failure("toolbar button for tag 旅行") }
    guard let rightClick = NSEvent.mouseEvent(
        with: .rightMouseDown, location: button.convert(.zero, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: m.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    else { throw Failure("custom tag right-click test event") }
    guard let menu = button.menu(for: rightClick),
      let palette = menu.item(withTitle: "标签颜色")?.submenu
    else { throw Failure("custom tag menu and palette") }
    guard let color = palette.item(withTitle: "蓝色"), let action = color.action else {
      throw Failure("custom tag blue menu action")
    }
    try require(
      menu.item(withTitle: "重命名…") != nil && menu.item(withTitle: "删除标签…") != nil
        && palette.item(withTitle: "自动配色")?.state == .on,
      "custom tag menu actions")
    let sent = NSApp.sendAction(action, to: color.target, from: color)
    try require(sent, "select native menu color")
    for _ in 0..<50 where m.tagColors["旅行"] != .blue {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(
      m.tagColors["旅行"] == .blue
        && button.menu(for: rightClick)?.item(withTitle: "标签颜色")?.submenu?
          .item(withTitle: "蓝色")?.state == .on,
      "chosen tag color and menu state")
    shot("tag-color")
    print("PASS native custom tag context menu and color selection")
  }

  func runJourneys() {
    journey(false) {
      m.panel.appearance = NSAppearance(named: .darkAqua)
      m.layout()
      after(0.4) {
        shot("list-results")
        journey(true) {
          m.settings = true
          m.panel.present(true)
          after(0.5) {
            shot("settings")
            Task { @MainActor in
              do {
                try await checkShortcutSettings()
                try await checkPreviewModeHelp()
                try await checkChangelogSettings()
              }
              catch {
                print("FAIL settings", error.localizedDescription)
                exit(16)
              }
              m.escape()
              m.setPrivateUnlockChoice(.custom, customMinutes: 75)
              m.setExcluded(["com.apple.Safari", "local.hypaste.uninstalled"])
              m.pause(5)
              after(0.1) {
                m.openSettings(sync: true)
                after(0.5) {
                  if let view = m.panel.contentView, let scroll = settingsScroll(view) {
                    var origin = scroll.contentView.bounds.origin
                    origin.y += scroll.documentView?.isFlipped == true ? -145 : 145
                    scroll.contentView.scroll(to: origin)
                    scroll.reflectScrolledClipView(scroll.contentView)
                  }
                  after(0.1) {
                    shot("settings-privacy")
                    m.pause(0)
                    m.setExcluded([])
                    m.setPrivateUnlockChoice(.fiveMinutes)
                    m.close()
                    after(0.1) { cycles(12, []) }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
func usage() -> rusage_info_v4 {
  var u = rusage_info_v4()
  _ = withUnsafeMutablePointer(to: &u) { p in
    p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
      proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
    }
  }
  return u
}
func benchmark(_ m: Controller, _ mode: String) throws {
  try sampleData(m)
  m.start()
  if mode == "sync" {
    let folder = try directory(m.db.root.appendingPathComponent("simulated"))
    m.activate(try Drive(folder: folder, secret: Vault.generate(), create: true))
  }
  if mode == "panel" { m.show() }
  after(4) {
    let u = usage()
    let start = CFAbsoluteTimeGetCurrent()
    var times = [Double]()
    var latency = [Double]()
    func copy(_ i: Int) {
      let before = CFAbsoluteTimeGetCurrent()
      m.clip.board.clearContents()
      m.clip.board.setString("模拟历史-\(i)", forType: .string)
      let copied = CFAbsoluteTimeGetCurrent()
      times.append((copied - before) * 1000)
      func check() {
        m.io.async {
          let found =
            (try? m.db.count(
              "SELECT count(*) FROM events WHERE instr(body,?||char(10))=1", ["模拟历史-\(i)"])) == 1
          DispatchQueue.main.async {
            if found {
              latency.append((CFAbsoluteTimeGetCurrent() - copied) * 1000)
            } else if CFAbsoluteTimeGetCurrent() - copied < 0.55 {
              after(0.01) { check() }
            }
          }
        }
      }
      check()
      if i < 99 { after(0.595) { copy(i + 1) } }
    }
    if mode == "batch" { copy(0) }
    after(60.2) {
      let end = usage()
      let duration = CFAbsoluteTimeGetCurrent() - start
      var ratio = mach_timebase_info_data_t()
      mach_timebase_info(&ratio)
      let cpu =
        Double((end.ri_user_time - u.ri_user_time) + (end.ri_system_time - u.ri_system_time))
        * Double(ratio.numer) / Double(ratio.denom) / 1e9 / duration * 100
      print(
        mode,
        String(
          format: "%.2fs %.3f%% CPU %.2f -> %.2f MiB", duration, cpu,
          Double(u.ri_phys_footprint) / Double(MiB), Double(end.ri_phys_footprint) / Double(MiB)),
        "interrupt", end.ri_interrupt_wkups - u.ri_interrupt_wkups, "idle",
        end.ri_pkg_idle_wkups - u.ri_pkg_idle_wkups, "disk bytes",
        end.ri_diskio_byteswritten - u.ri_diskio_byteswritten)
      if !times.isEmpty {
        stats("board write", times)
        print("indexed", latency.count, "of", times.count)
        if !latency.isEmpty { stats("detected", latency) }
      }
      app.terminate(nil)
    }
  }
}
