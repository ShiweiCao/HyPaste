import AppKit

let args = CommandLine.arguments
let app = NSApplication.shared
if args.contains("--test") {
  do {
    try regression()
    exit(0)
  } catch {
    print(error.localizedDescription)
    exit(1)
  }
}
if args.count > 1, args[1].hasPrefix("--probe") {
  try probe(args[1])
  exit(0)
}
let testMode = args.contains("--smoke") || args.contains("--screens") || args.contains("--bench")
class Delegate: NSObject, NSApplicationDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  var model: Controller!
  private(set) var statusMenu = NSMenu()
  static func opensMenu(_ type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> Bool {
    type == .rightMouseUp || modifiers.contains(.control)
  }

  @objc func statusClick(_ sender: NSStatusBarButton) {
    let event = NSApp.currentEvent
    if Self.opensMenu(event?.type, modifiers: event?.modifierFlags ?? []) {
      menu()
      let point = NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 3 : -3)
      statusMenu.popUp(positioning: nil, at: point, in: sender)
    } else {
      model.toggle()
    }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let root =
        testMode
        ? fm.temporaryDirectory.appendingPathComponent(uuid())
        : try fm.url(
          for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("QingTie")
      if !testMode {
        let others = NSRunningApplication.runningApplications(
          withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.qingtie.QuickPaste")
        if others.contains(where: { $0 != .current }) {
          app.terminate(nil)
          return
        }
      }
      let m = try Controller(root: root, test: testMode)
      model = m
      #if HYPASTE_RELEASE
        if !testMode { m.updates = AppUpdates() }
      #endif
      item.button?.target = self
      item.button?.action = #selector(statusClick(_:))
      item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
      m.onMenu = { [weak self] in self?.menu() }
      menu()
      if args.contains("--smoke") {
        print("menu", item.button != nil, "fts5", m.db.fts)
        print("accessibility", AXIsProcessTrusted(), "post events", CGPreflightPostEventAccess())
        m.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { app.terminate(nil) }
      } else if args.contains("--screens") {
        try screens(m)
      } else if args.contains("--bench") {
        try benchmark(m, args.last!)
      } else {
        m.start()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
          self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [
          NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
          NSWorkspace.sessionDidResignActiveNotification,
        ] {
          center.addObserver(self, selector: #selector(secure), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
          self, selector: #selector(secure), name: Notification.Name("com.apple.screenIsLocked"),
          object: nil)
        NotificationCenter.default.addObserver(
          self, selector: #selector(account), name: .NSUbiquityIdentityDidChange, object: nil)
        NotificationCenter.default.addObserver(
          self, selector: #selector(hide),
          name: NSApplication.didChangeScreenParametersNotification, object: nil)
      }
    } catch {
      if testMode {
        print("FAIL", error.localizedDescription)
        exit(1)
      }
      let alert = NSAlert()
      alert.messageText = "无法启动轻贴"
      alert.informativeText = error.localizedDescription
      alert.runModal()
      app.terminate(nil)
    }
  }
  @objc func wake() {
    model?.scheduleSync(now: true)
    model?.cleanup()
  }
  @objc func hide() { model?.close() }
  @objc func secure() {
    model?.lockPrivate()
    model?.close()
  }
  @objc func account() {
    if model?.cloud == true {
      model.disconnect()
      model.hint = "iCloud 账户已变更，已关闭同步"
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    guard let m = model else { return }
    m.timer?.invalidate()
    m.io.sync {}
    if testMode {
      m.clip.board.releaseGlobally()
      try? fm.removeItem(at: m.db.root)
    }
  }
  func menu() {
    guard let m = model else { return }
    item.button?.image = NSImage(
      systemSymbolName: m.clip.paused ? "pause.circle" : "doc.on.clipboard",
      accessibilityDescription: "轻贴")
    let menu = NSMenu()
    func add(_ title: String, _ action: Selector?, _ tag: Int = 0) {
      let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      i.target = self
      i.tag = tag
    }
    add("打开轻贴     ⇧⌘" + (m.prefs.string(forKey: "hot") ?? "V"), #selector(toggle))
    if !m.hint.isEmpty { add(m.hint, nil) }
    if !m.queue.isEmpty { add("顺序粘贴 · 剩余 \(m.queue.count) 条", #selector(next)) }
    menu.addItem(.separator())
    if m.clip.paused {
      add("恢复记录", #selector(pause(_:)))
    } else {
      add("暂停 5 分钟", #selector(pause(_:)), 5)
      add("暂停 30 分钟", #selector(pause(_:)), 30)
    }
    add("设置…", #selector(settings))
    #if HYPASTE_RELEASE
      if let updates = m.updates {
        let check = menu.addItem(
          withTitle: "检查更新…", action: #selector(AppUpdates.check), keyEquivalent: "")
        check.target = updates
      }
    #endif
    menu.addItem(.separator())
    add("退出轻贴", #selector(quit))
    statusMenu = menu
  }
  @objc func toggle() { model.toggle() }
  @objc func pause(_ i: NSMenuItem) { model.pause(i.tag) }
  @objc func settings() {
    model.settings = true
    model.show()
  }
  @objc func next() { model.next() }
  @objc func quit() { app.terminate(nil) }
}
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
