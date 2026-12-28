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
  func shot(_ name: String) {
    guard let view = m.panel.contentView,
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
    let original = m.selected
    click(.control)
    try require(m.selected == original, "control click")
    let start = CFAbsoluteTimeGetCurrent()
    click()
    let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
    try require(m.current == m.items[1] && host.rootView.selected, "immediate press selection")
    m.select(m.items[0])
    click(.command)
    try require(m.selected.count == 2, "command click")
    click(.command, count: 2)
    try require(m.selected.count == 2, "second mouse-down ignored")
    m.select(m.items[0])
    click(.shift)
    try require(m.selected.count == 2, "shift click")
    m.select(m.items[0])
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
      labels == ["800 × 800", "360 × 720", "800 × 800", "1100 × 496"], "original dimensions")
    try await Task.sleep(nanoseconds: 220_000_000)
    shot("image-cards")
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
      m.locate(hit)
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
  after(0.8) {
    shot("cards")
    Task { @MainActor in
      do {
        try checkTabTargets()
        try checkSelection()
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
        shot("link-space")
        m.escape()
        print("PASS offline HTML / title / icon / cover / space preview")
        try await checkPrivateUI()
        runJourneys()
      } catch {
        print("FAIL preview", error.localizedDescription)
        exit(12)
      }
    }
  }
  @MainActor func checkPrivateUI() async throws {
    try require(
      m.privateMinutes == 5 && !m.privateUnlocked && m.privateTabHelp == nil,
      "private defaults")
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
    m.privateMinutes = 1
    try require(
      !m.privateUnlocked && m.prefs.integer(forKey: "privateMinutes") == 1,
      "shorter preference locks immediately")
    m.privateMinutes = 5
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
    m.simulatePrivateAccess()
    delegate.secure()
    try require(
      !m.privateUnlocked && !m.panel.isVisible && m.clip.board.changeCount == count,
      "sleep clears private access")
    m.show()
    print(
      "PASS timed private access / tooltip states / tab switching / reopen / manual lock / settings / timeout / lock screen"
    )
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
            m.close()
            after(0.1) { cycles(12, []) }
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
