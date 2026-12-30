import LocalAuthentication
import QuickLookThumbnailing
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// Keep the original pixel dimensions separate from the downsampled thumbnail.
final class ThumbnailAsset {
  let image: NSImage
  let dimensions: String?
  init(_ image: NSImage, dimensions: String? = nil) {
    self.image = image
    self.dimensions = dimensions
  }

  static func bitmap(_ source: CGImageSource?, limit: Int) -> ThumbnailAsset? {
    guard let source,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      let cg = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: limit,
        ] as CFDictionary)
    else { return nil }
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    let (w, h) = (5...8).contains(orientation) ? (height, width) : (width, height)
    return ThumbnailAsset(NSImage(cgImage: cg, size: .zero), dimensions: "\(w) × \(h)")
  }

  static func imageFile(_ name: String) -> Bool {
    guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else {
      return false
    }
    return type.conforms(to: .image)
  }
}

struct ReturnPoint {
  var filter: Filter
  var items: [Entry]
  let selected: [String], list: Bool, offset: NSPoint
  let searchDisplay: SearchDisplay
  var needsReload = false
}
struct SearchDisplay {
  var query = ""
  var excerpts: [String: String] = [:]
}
enum PrivateUnlockChoice: Int, CaseIterable {
  case fiveMinutes = 5
  case thirtyMinutes = 30
  case oneHour = 60
  case sixHours = 360
  case session = 0
  case custom = -1

  static let customRange = 1...(Int.max / 60)

  var title: String {
    switch self {
    case .fiveMinutes: "5 分钟"
    case .thirtyMinutes: "30 分钟"
    case .oneHour: "1 小时"
    case .sixHours: "6 小时"
    case .session: "永久"
    case .custom: "自定义分钟…"
    }
  }
}
private final class CachedEntryDetails {
  let value: EntryDetails
  init(_ value: EntryDetails) { self.value = value }
}
final class Controller: NSObject, ObservableObject {
  static let retentionDaysRange = 1...Int.max
  static let storageMBRange = 1...100_000
  private static let openShortcutFailureHint = "唤起快捷键不可用，请在设置中更换"

  let db: Store, clip: Clipboard, prefs: UserDefaults, test: Bool
  let io = DispatchQueue(label: "qing.history", qos: .userInitiated)
  let media = OperationQueue()
  let cache = NSCache<NSString, ThumbnailAsset>()
  private let detailsCache = NSCache<NSString, CachedEntryDetails>()
  let temp: URL
  let shortcuts: Shortcuts
  let links = LinkPreviews()
  #if HYPASTE_RELEASE
    var updates: AppUpdates?
  #endif
  var panel: Panel!
  weak var scroll: NSScrollView?
  weak var search: NSSearchField?
  weak var privateTabButton: TabButton?
  var tipWork: DispatchWorkItem?
  @Published var tipVisible = false
  var searchClicked = false
  @Published var pasteAuthorized = Recipient.authorized
  var recipient: Recipient?
  var onMenu: (() -> Void)?
  var timer: Timer?
  private var authentication: LAContext?
  private var privacyTimer: Timer?
  private var privateTagAccess: PrivateTagAccess?
  @Published private(set) var privateUnlockStart: TimeInterval?
  var pendingSamples = 0
  var task: DispatchWorkItem?
  var generation = 0
  var suspended: Date?
  var drive: Drive?
  var syncTask: DispatchWorkItem?
  var syncEpoch = 0
  var sender: Share?
  var drag: Entry?
  var dialog = false
  var session = 0
  @Published private(set) var shortcutRecording: ShortcutRecording?
  @Published private(set) var shortcutFailures: Set<ShortcutAction> = []
  var canLoad = true
  var loading = false
  @Published var list: Bool
  @Published var cardSize: CardSize {
    didSet { prefs.set(cardSize.rawValue, forKey: "cardPreset") }
  }
  @Published var filter = Filter() {
    didSet {
      if oldValue.hasFacets != filter.hasFacets { panel.adjustForAccessoryRows() }
    }
  }
  @Published private(set) var searchDisplay = SearchDisplay()
  @Published var items: [Entry] = []
  @Published var selected: [String] = []
  @Published var back: ReturnPoint?
  @Published var anchor: Entry? {
    didSet {
      if (oldValue == nil) != (anchor == nil) { panel.adjustForAccessoryRows() }
    }
  }
  @Published var preview: Entry?
  @Published var largeText = ""
  @Published var quickURL: URL?
  @Published var tags: [String] = []
  @Published var tagColors: [String: TagColor] = [:]
  @Published var sources: [String] = []
  @Published var devices: [String: String] = [:]
  @Published var hint = ""
  @Published var queue: [Entry] = []
  @Published var done: [Entry] = []
  @Published var cloud = false
  @Published var syncStatus = "仅本机"
  @Published var settings = false {
    didSet { if !settings { cancelShortcutRecording() } }
  }
  private(set) var opensSyncSettings = false
  @Published var fileProgress: Progress?
  @Published var revision = 0
  var current: Entry? { items.first { $0.id == selected.last } }
  var chosen: [Entry] { selected.compactMap { id in items.first { $0.id == id } } }
  init(root: URL, test: Bool) throws {
    self.test = test
    shortcuts = Shortcuts(live: !test)
    db = try Store(root)
    if test { db.machine = "测试 Mac" }
    temp = try directory(root.appendingPathComponent("Working"))
    for url in try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
    where UUID(uuidString: url.lastPathComponent) != nil { try? fm.removeItem(at: url) }
    prefs = test ? UserDefaults(suiteName: uuid())! : .standard
    prefs.register(defaults: [
      "days": 90, "mb": 2048, "images": true, "privateMinutes": 5,
      "recordsRemoteClipboard": true,
    ])
    list = prefs.bool(forKey: "list")
    cardSize = CardSize(rawValue: prefs.string(forKey: "cardPreset") ?? "") ?? .medium
    clip = Clipboard(test ? NSPasteboard.withUniqueName() : .general)
    super.init()
    syncEpoch = prefs.integer(forKey: "epoch")
    media.maxConcurrentOperationCount = 2
    cache.totalCostLimit = 12 * MiB
    detailsCache.countLimit = 64
    panel = Panel(self)
    applySettings()
    if !test {
      shortcuts.onPress = { [weak self] action in
        guard let self, self.shortcutRecording == nil else { return }
        switch action {
        case .open: self.toggle()
        case .next: self.next()
        case .copyWithoutHistory: self.copyWithoutHistory()
        }
      }
      if prefs.bool(forKey: "cloud") { resumeDrive() }
      cleanup()
    }
  }
  func start() {
    if let until = prefs.object(forKey: "until") as? Date, until > Date() {
      suspended = until
      clip.paused = true
    }
    timer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] _ in
      self?.poll()
    }
    timer?.tolerance = 0.065
  }
  func applySettings() {
    clip.excluded = Set(
      (prefs.string(forKey: "excluded") ?? "").split(whereSeparator: {
        $0 == "," || $0 == "，" || $0.isWhitespace
      }).map(String.init))
    clip.skipCodes = prefs.bool(forKey: "otp")
    clip.recordsRemote = prefs.bool(forKey: "recordsRemoteClipboard")
    io.async { self.db.images = self.prefs.bool(forKey: "images") }
    refreshShortcuts()
  }
  func setRecordsRemoteClipboard(_ enabled: Bool) {
    prefs.set(enabled, forKey: "recordsRemoteClipboard")
    clip.recordsRemote = enabled
    objectWillChange.send()
  }
  func pause(_ minutes: Int) {
    suspended = minutes > 0 ? Date().addingTimeInterval(Double(minutes * 60)) : nil
    prefs.set(suspended, forKey: "until")
    clip.paused = suspended != nil
    onMenu?()
    objectWillChange.send()
  }
  func poll() {
    if observeCopyWithoutHistory() { return }
    if let until = suspended {
      if until <= Date() { pause(0) }
      return
    }
    guard clip.changed, pendingSamples < 8 else { return }
    let front = test ? nil : NSWorkspace.shared.frontmostApplication
    let bundle = front?.bundleIdentifier ?? ""
    guard let snap = clip.sample(source: bundle) else { return }
    let e = snap.entry(source: front?.localizedName, bundle: bundle)
    pendingSamples += 1
    io.async {
      defer { DispatchQueue.main.async { self.pendingSamples -= 1 } }
      do {
        let result = try self.db.save(snap.payload(), info: e)
        if result.seq % 100 == 0 { try self.trim() }
        DispatchQueue.main.async { self.changed() }
      } catch { self.failure(error) }
    }
  }
  func trim() throws {
    try db.trim(
      days: historyLimit("days", in: Self.retentionDaysRange),
      bytes: historyLimit("mb", in: Self.storageMBRange) * MiB)
  }
  func historyLimit(_ key: String, in range: ClosedRange<Int>) -> Int {
    min(range.upperBound, max(range.lowerBound, prefs.integer(forKey: key)))
  }
  func cleanup() { perform { try self.trim() } }
  func failure(_ error: Error) {
    let message = (error as? Failure)?.errorDescription ?? "操作未完成，请检查文件权限或可用空间"
    DispatchQueue.main.async {
      self.hint = message
      self.onMenu?()
    }
  }
  func perform(_ body: @escaping () throws -> Void) {
    io.async { do { try body() } catch { self.failure(error) } }
  }
  func changed() {
    if panel.isVisible && anchor == nil { reload(reset: false) }
    scheduleSync()
  }
  func toggle() { if panel.isVisible { close() } else { show() } }
  func openSettings(sync: Bool = false) {
    opensSyncSettings = sync
    settings = true
    if panel.isVisible { panel.present(list) } else { show() }
  }
  func show() {
    searchClicked = false
    session += 1
    pasteAuthorized = Recipient.authorized
    recipient = test ? nil : Recipient()
    hint = shortcutFailures.contains(.open) ? Self.openShortcutFailureHint : ""
    panel.present(list)
    reload()
  }
  func close() {
    cancelAuthentication()
    panel.orderOut(nil)
    settings = false
    opensSyncSettings = false
    recipient = nil
    clearResults()
    filter = Filter()
  }

  // A tab change invalidates pending reads, but leaves the unlock deadline alone.
  private func clearResults() {
    panel.dismissImageHover()
    revokePrivateTags()
    hidePrivateTip()
    searchClicked = false
    session += 1
    generation += 1
    task?.cancel()
    media.cancelAllOperations()
    links.cancel()
    drag = nil
    quickURL = nil
    preview = nil
    largeText = ""
    back = nil
    anchor = nil
    items = []
    searchDisplay = SearchDisplay()
    selected = []
    tags = []
    tagColors = [:]
    sources = []
    devices = [:]
    cache.removeAllObjects()
    detailsCache.removeAllObjects()
  }
  func layout() {
    list.toggle()
    prefs.set(list, forKey: "list")
    panel.present(list)
    reveal()
  }
  func apply(_ f: Filter) {
    hidePrivateTip()
    searchClicked = false
    guard !f.privateOnly || privateUnlocked else { return }
    if filter.privateOnly != f.privateOnly { clearResults() }
    filter = f
    reload()
  }
  func filterSource(_ entry: Entry) {
    let source = entry.displaySource
    guard canAccess(entry), !source.isEmpty, source != filter.source else { return }
    filter.source = source
    reload()
  }
  func reload(reset: Bool = true, more: Bool = false) {
    if filter.privateOnly && !privateUnlocked {
      lockPrivate()
      return
    }
    if more && (loading || !canLoad) { return }
    if !more { panel.dismissImageHover() }
    generation += 1
    let version = generation
    let criteria = filter
    let wanted = anchor
    let offset = more ? items.count : 0
    let limit = wanted == nil ? (reset || more ? 120 : max(120, items.count)) : Int.max
    task?.cancel()
    loading = true
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      do {
        let rows = try self.db.find(criteria, limit: limit, offset: offset)
        let excerpts = (try? self.db.searchExcerpts(in: rows, for: criteria.query)) ?? [:]
        let meta = try self.db.catalog(locked: criteria.privateOnly)
        DispatchQueue.main.async {
          guard version == self.generation else { return }
          if criteria.privateOnly && !self.privateUnlocked {
            self.lockPrivate()
            return
          }
          self.loading = false
          self.canLoad = rows.count == limit
          self.tags = meta.0
          self.sources = meta.1
          self.devices = meta.2
          self.tagColors = meta.3
          if more {
            if self.searchDisplay.query == criteria.query && !excerpts.isEmpty {
              self.searchDisplay.excerpts.merge(excerpts, uniquingKeysWith: { _, fresh in fresh })
            }
            self.items += rows
            return
          }
          self.searchDisplay = SearchDisplay(query: criteria.query, excerpts: excerpts)
          self.items = rows
          if reset { self.selected = wanted.map { [$0.id] } ?? [] }
          self.selected = self.selected.filter { id in rows.contains { $0.id == id } }
          if self.selected.isEmpty, let first = rows.first { self.selected = [first.id] }
          if reset { self.reveal() }

        }
      } catch {
        self.failure(error)
        DispatchQueue.main.async { self.loading = false }
      }
    }
    task = work
    io.asyncAfter(deadline: .now() + (criteria.query.isEmpty || more ? 0 : 0.055), execute: work)
  }
  func reveal() { DispatchQueue.main.async { self.revision += 1 } }
  func select(_ e: Entry, flags: NSEvent.ModifierFlags = []) {
    if !items.contains(e) { return }
    focusResults()
    if flags.contains(.command) {
      if selected.contains(e.id) {
        selected.removeAll { $0 == e.id }
      } else {
        selected.append(e.id)
      }
    } else if flags.contains(.shift),
      let start = items.firstIndex(where: { $0.id == selected.first }),
      let end = items.firstIndex(of: e)
    {
      let range = items[min(start, end)...max(start, end)].map(\.id)
      selected = end < start ? Array(range.reversed()) : range
    } else {
      selected = [e.id]
    }
  }
  func focusResults() {
    searchClicked = false
    if search?.currentEditor() != nil { panel.makeFirstResponder(nil) }
  }
  func move(_ n: Int, extend: Bool) {
    guard !items.isEmpty else { return }
    focusResults()
    let i = items.firstIndex(where: { $0.id == selected.last }) ?? 0
    let dest = items[max(0, min(items.count - 1, i + n))]
    if extend && !selected.contains(dest.id) {
      selected.append(dest.id)
    } else {
      selected = [dest.id]
    }
    reveal()
  }
  func locate(_ e: Entry) {
    guard canAccess(e) else { return }
    if back == nil {
      back = ReturnPoint(
        filter: filter, items: items, selected: selected, list: list,
        offset: scroll?.contentView.bounds.origin ?? .zero, searchDisplay: searchDisplay)
    }
    anchor = e
    apply(Filter(privateOnly: e.locked))
  }
  func restore() {
    guard let back else { return }
    if back.filter.privateOnly && !privateUnlocked {
      lockPrivate()
      return
    }
    generation += 1
    loading = false
    task?.cancel()
    anchor = nil
    self.back = nil
    filter = back.filter
    searchDisplay = back.searchDisplay
    items = back.items
    selected = back.selected
    canLoad = true
    if back.needsReload { reload(reset: false) }
    if list != back.list {
      list = back.list
      prefs.set(list, forKey: "list")
      panel.present(list)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      self?.scroll?.contentView.scroll(to: back.offset)
    }
  }
  func escape() {
    if quickURL != nil {
      quickURL = nil
    } else if preview != nil {
      preview = nil
      largeText = ""
    } else if settings {
      settings = false
      opensSyncSettings = false
      applySettings()
      cleanup()
      panel.present(list)
    } else if back != nil {
      restore()
    } else if !filter.query.isEmpty {
      filter.query = ""
      reload()
    } else {
      close()
    }
  }
  private var legacyPrivateMinutes: Int { min(60, max(1, prefs.integer(forKey: "privateMinutes"))) }

  var privateUnlockChoice: PrivateUnlockChoice {
    if let raw = prefs.object(forKey: "privateUnlockChoice") as? Int,
      let choice = PrivateUnlockChoice(rawValue: raw)
    {
      return choice
    }
    return PrivateUnlockChoice(rawValue: legacyPrivateMinutes) ?? .custom
  }
  var privateCustomMinutes: Int {
    let minutes = prefs.integer(forKey: "privateCustomMinutes")
    return PrivateUnlockChoice.customRange.contains(minutes) ? minutes : legacyPrivateMinutes
  }
  func setPrivateUnlockChoice(_ choice: PrivateUnlockChoice, customMinutes: Int? = nil) {
    let wasUnlocked = privateUnlocked
    if choice == .custom {
      guard let minutes = customMinutes, PrivateUnlockChoice.customRange.contains(minutes) else {
        return
      }
      prefs.set(minutes, forKey: "privateCustomMinutes")
    }
    prefs.set(choice.rawValue, forKey: "privateUnlockChoice")
    revokePrivateTags()
    objectWillChange.send()
    guard privateUnlockStart != nil else { return }
    if wasUnlocked { schedulePrivacyLock() } else { lockPrivate() }
  }
  private var remainingPrivateTime: TimeInterval {
    guard let start = privateUnlockStart else { return 0 }
    let choice = privateUnlockChoice
    if choice == .session { return .infinity }
    let minutes = choice == .custom ? privateCustomMinutes : choice.rawValue
    return Double(minutes) * 60 - (ProcessInfo.processInfo.systemUptime - start)
  }
  var privateUnlocked: Bool { remainingPrivateTime > 0 }
  func canManageTag(_ tag: CustomTag) -> Bool {
    panel.isVisible && !settings && filter.privateOnly == tag.locked
      && (!tag.locked || privateUnlocked) && tags.contains(tag.name)
  }
  func permitTag(_ tag: CustomTag) -> TagPermit? {
    guard canManageTag(tag) else { return nil }
    guard tag.locked else { return TagPermit() }
    let access = privateTagAccess ?? PrivateTagAccess()
    privateTagAccess = access
    let now = ProcessInfo.processInfo.systemUptime
    return TagPermit(access: access, deadline: now + remainingPrivateTime)
  }
  private func revokePrivateTags() {
    privateTagAccess?.revoke()
    privateTagAccess = nil
  }
  var onPrivateTab: Bool { filter.privateOnly && filter.tag.isEmpty }
  var privateTabHelp: String? {
    onPrivateTab && privateUnlocked ? "再次点击上锁" : nil
  }
  func canAccess(_ e: Entry) -> Bool { !e.locked || (filter.privateOnly && privateUnlocked) }

  func selectPrivateTab() {
    if onPrivateTab && privateUnlocked {
      lockPrivate()
    } else {
      openPrivate()
    }
  }

  func openPrivate() {
    guard authentication == nil else { return }
    if privateUnlocked {
      back = nil
      anchor = nil
      apply(Filter(privateOnly: true))
      showPrivateTip(transient: true)
      return
    }
    if privateUnlockStart != nil { lockPrivate() }
    guard !test else { return }
    let ticket = session
    let context = LAContext()
    authentication = context
    dialog = true
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "查看轻贴私密分组") {
      [weak self] ok, _ in
      DispatchQueue.main.async {
        guard let self, self.authentication === context else { return }
        self.authentication = nil
        self.dialog = false
        guard ok, ticket == self.session, self.panel.isVisible else { return }
        self.beginPrivateAccess()
      }
    }
  }

  private func cancelAuthentication() {
    guard let context = authentication else { return }
    authentication = nil
    dialog = false
    context.invalidate()
  }

  private func beginPrivateAccess(elapsed: TimeInterval = 0) {
    privateUnlockStart = ProcessInfo.processInfo.systemUptime - elapsed
    schedulePrivacyLock()
    if privateUnlocked {
      hint = ""
      apply(Filter(privateOnly: true))
      showPrivateTip(transient: true)
    }
  }
  func simulatePrivateAccess(elapsed: TimeInterval = 0) {
    precondition(test)
    beginPrivateAccess(elapsed: elapsed)
  }

  private func schedulePrivacyLock() {
    privacyTimer?.invalidate()
    privacyTimer = nil
    let remaining = remainingPrivateTime
    guard remaining > 0 else {
      lockPrivate()
      return
    }
    guard remaining.isFinite else { return }
    // Keep the interval representable by the run loop even for the largest custom duration.
    let timer = Timer(timeInterval: min(remaining, 86400), repeats: false) { [weak self] _ in
      guard let self else { return }
      if self.privateUnlocked { self.schedulePrivacyLock() } else { self.lockPrivate() }
    }
    privacyTimer = timer
    RunLoop.main.add(timer, forMode: .common)
    RunLoop.main.add(timer, forMode: .modalPanel)
  }

  func lockPrivate() {
    cancelAuthentication()
    revokePrivateTags()
    privacyTimer?.invalidate()
    privacyTimer = nil
    privateUnlockStart = nil
    guard filter.privateOnly else { return }
    if dialog && NSApp.modalWindow != nil { NSApp.stopModal(withCode: .abort) }
    apply(Filter())
    hint = ""
  }

  @MainActor func legacyDetails(_ e: Entry) async -> EntryDetails? {
    guard canAccess(e) else { return nil }
    let key = e.hash as NSString
    if let cached = detailsCache.object(forKey: key) { return cached.value }
    let ticket = session
    let value = await withCheckedContinuation { resume in
      io.async(execute: DispatchWorkItem {
        let payload = try? self.db.payload(e)
        resume.resume(returning: payload.flatMap { EntryDetails.make($0, kind: e.kind) })
      })
    }
    guard session == ticket, canAccess(e), let value else { return nil }
    detailsCache.setObject(CachedEntryDetails(value), forKey: key)
    return value
  }
  func read(_ e: Entry, _ body: @escaping (Payload) throws -> Void) {
    guard canAccess(e) else { return }
    let ticket = session
    perform {
      let payload = try self.db.payload(e)
      DispatchQueue.main.async {
        guard self.session == ticket, self.canAccess(e) else { return }
        do { try body(payload) } catch { self.failure(error) }
      }
    }
  }
  func update(_ entry: Entry, _ mutate: @escaping (inout Entry) -> Void) {
    guard canAccess(entry) else { return }
    perform {
      var e = entry
      mutate(&e)
      let saved = try self.db.save(self.db.payload(entry), info: e, edit: true)
      DispatchQueue.main.async {
        for i in self.queue.indices where self.queue[i].id == saved.id { self.queue[i] = saved }
      }
      DispatchQueue.main.async {
        self.changed()
        if self.anchor != nil { self.reload(reset: false) }
      }
    }
  }
  func delete(_ records: [Entry]) {
    guard !records.isEmpty, records.allSatisfy(canAccess) else { return }
    for record in records where record.kind == .link { links.cancel(record.id, model: self) }
    let ids = records.map(\.id)
    let removed = Set(ids)
    let next = items.firstIndex(where: { removed.contains($0.id) }).flatMap { index in
      items.dropFirst(index).first(where: { !removed.contains($0.id) }) ?? items.prefix(index).last
    }
    let ticket = session
    queue.removeAll { ids.contains($0.id) }
    done.removeAll { ids.contains($0.id) }
    bindQueue()
    perform {
      try self.db.remove(ids)
      DispatchQueue.main.async {
        if self.session == ticket {
          self.back = nil
          self.anchor = nil
          if self.selected.contains(where: removed.contains) {
            self.selected = next.map { [$0.id] } ?? []
          }
        }
        self.changed()
      }
    }
  }
  func add(_ p: Payload, locked: Bool = false, send: Bool = false) {
    perform {
      try self.db.save(p, info: Entry(locked: locked), sendFile: send)
      DispatchQueue.main.async { self.changed() }
    }
  }
  func doubleClick(_ entry: Entry) {
    guard items.contains(entry), canAccess(entry) else { return }
    select(entry)
    paste([entry])
  }
  func paste(_ records: [Entry], mode: String = "", viaQueue: Bool = false) {
    guard !records.isEmpty, records.allSatisfy(canAccess) else { return }
    panel.dismissImageHover()
    let ticket = session
    let target = viaQueue && !panel.isVisible ? Recipient() : recipient
    perform {
      let values = try records.map { try self.db.payload($0) }
      DispatchQueue.main.async {
        do {
          guard self.session == ticket, records.allSatisfy(self.canAccess) else { return }
          var out = try zip(values, records).flatMap {
            try $0.output($1, mode: mode, in: self.temp)
          }
          if out.count > 1 && out.allSatisfy({ $0.string(forType: .string) != nil }) {
            let item = NSPasteboardItem()
            item.setString(
              out.compactMap { $0.string(forType: .string) }.joined(separator: "\n"),
              forType: .string)
            out = [item]
          }
          try self.clip.write(out)
          let count = self.clip.board.changeCount
          if viaQueue && self.queue.first?.id == records.first?.id {
            self.done.append(self.queue.removeFirst())
            self.bindQueue()
          }
          self.close()
          if self.test { return }
          guard Recipient.authorized else {
            self.toast("已复制，需开启辅助功能才能自动粘贴")
            return
          }
          guard let target else {
            self.toast("未找到目标窗口，已复制，请按 ⌘V")
            return
          }
          let closedSession = self.session
          target.deliver(
            whileValid: {
              self.session == closedSession && self.clip.board.changeCount == count
                && !self.panel.isVisible
            }, failure: { self.toast($0) })
        } catch { self.failure(error) }
      }
    }
  }
  func enablePaste() {
    guard !test else { return }
    close()
    if !AXIsProcessTrusted() {
      let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
    } else if !CGPreflightPostEventAccess() {
      _ = CGRequestPostEventAccess()
    } else if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }
  func toast(_ message: String) {
    toast(message, duration: 2)
  }
  func toast(_ message: String, duration: TimeInterval) {
    let note = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 48),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    note.level = .floating
    note.ignoresMouseEvents = true
    note.isOpaque = false
    note.backgroundColor = .clear
    note.contentView = NSHostingView(
      rootView: Text(message).frame(width: 300, height: 48).background(
        .regularMaterial, in: Capsule()))
    note.center()
    note.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + duration) { note.orderOut(nil) }
  }
  func shortcut(_ action: ShortcutAction) -> Shortcut? { action.shortcut(in: prefs) }

  func shortcutMenuSuffix(_ action: ShortcutAction) -> String {
    guard !shortcutFailures.contains(action), let shortcut = shortcut(action) else { return "" }
    return "     " + shortcut.display
  }

  private func refreshShortcuts() {
    if !test && shortcutRecording == nil {
      for action in ShortcutAction.allCases { refreshShortcut(action) }
    }
    onMenu?()
  }

  private func refreshShortcut(_ action: ShortcutAction) {
    let value = action == .next && queue.isEmpty ? nil : shortcut(action)
    let failed = !shortcuts.bind(action, value)
    if failed != shortcutFailures.contains(action) {
      if failed { shortcutFailures.insert(action) } else { shortcutFailures.remove(action) }
    }
    if action == .open, !failed, hint == Self.openShortcutFailureHint { hint = "" }
  }

  func beginShortcutRecording(_ action: ShortcutAction, modifiers: NSEvent.ModifierFlags) {
    guard settings else { return }
    shortcuts.unbindAll()
    shortcutRecording = ShortcutRecording(action: action, modifiers: modifiers)
  }

  func cancelShortcutRecording() {
    guard shortcutRecording != nil else { return }
    shortcutRecording = nil
    refreshShortcuts()
  }

  func clearShortcut(_ action: ShortcutAction) {
    action.save(nil, in: prefs)
    if shortcutRecording != nil {
      cancelShortcutRecording()
    } else {
      objectWillChange.send()
      refreshShortcuts()
    }
  }

  func recordShortcutEvent(_ event: NSEvent) -> Bool {
    guard var recording = shortcutRecording else { return false }
    let modifiers = event.modifierFlags.intersection(Shortcut.modifiers)
    switch event.type {
    case .flagsChanged:
      if modifiers != recording.modifiers { shortcutRecording?.modifiers = modifiers }
      return true
    case .keyUp: return true
    case .keyDown: break
    default: return false
    }
    if event.keyCode == 53 {
      cancelShortcutRecording()
      return true
    }
    if event.keyCode == 48, modifiers.subtracting(.shift).isEmpty {
      cancelShortcutRecording()
      return false
    }
    guard !event.isARepeat else { return true }
    recording.modifiers = modifiers
    let choice = Shortcut(event.keyCode, modifiers)
    if let problem = choice.problem {
      recording.problem = problem
    } else if let other = ShortcutAction.allCases.first(where: {
      $0 != recording.action && shortcut($0) == choice
    }) {
      recording.problem = "这个快捷键已用于“\(other.title)”。"
    } else if !test && !shortcuts.bind(recording.action, choice) {
      recording.problem = "这个快捷键已被系统或其他应用占用。"
    } else {
      recording.action.save(choice, in: prefs)
      cancelShortcutRecording()
      return true
    }
    shortcutRecording = recording
    return true
  }

  func bindQueue() {
    if !test && shortcutRecording == nil { refreshShortcut(.next) }
    onMenu?()
  }
  func next() { if let first = queue.first { paste([first], viaQueue: true) } }
  func enqueue(_ entries: [Entry]) {
    guard entries.allSatisfy({ !$0.locked }) else {
      hint = "私密记录不能加入队列"
      return
    }
    queue += entries
    bindQueue()
  }
  func showPreview(_ e: Entry, systemQuickLook: Bool = false) {
    panel.dismissImageHover()
    read(e) { p in
      if e.kind == .files
        && (systemQuickLook || p.names.count != 1
          || !ThumbnailAsset.imageFile(p.names[0]))
      {
        self.quickURL = try p.urls(in: self.temp).first
      } else {
        self.largeText = e.kind == .color ? e.output : p.text
        self.preview = e
      }
    }
  }
  func thumb(_ e: Entry, expanded: Bool, completion: @escaping (ThumbnailAsset) -> Void) {
    let key = e.hash
    let limit = expanded ? 1600 : 600
    if !expanded, let hit = cache.object(forKey: key as NSString) {
      completion(hit)
      return
    }
    perform {
      let p = try self.db.payload(e)
      self.media.addOperation {
        func finish(_ asset: ThumbnailAsset) {
          if !expanded {
            let cost = Int(asset.image.size.width * asset.image.size.height) * 4
            self.cache.setObject(asset, forKey: key as NSString, cost: max(cost, 4096))
          }
          DispatchQueue.main.async { completion(asset) }
        }
        if let data = p.image,
          let asset = ThumbnailAsset.bitmap(
            CGImageSourceCreateWithData(data as CFData, nil), limit: limit)
        {
          finish(asset)
        } else if let copy = p.copies.first, ThumbnailAsset.imageFile(copy.name),
          let asset = ThumbnailAsset.bitmap(
            CGImageSourceCreateWithData(copy.data as CFData, nil), limit: limit)
        {
          finish(asset)
        } else if let file = p.files.first, let u = try? file.resolve() {
          if !file.folder, ThumbnailAsset.imageFile(u.lastPathComponent),
            let asset = ThumbnailAsset.bitmap(
              CGImageSourceCreateWithURL(u as CFURL, nil), limit: limit)
          {
            finish(asset)
            return
          }
          let request = QLThumbnailGenerator.Request(
            fileAt: u, size: CGSize(width: 220, height: 170), scale: 2, representationTypes: .all)
          QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumb, _ in
            finish(ThumbnailAsset(thumb?.nsImage ?? NSWorkspace.shared.icon(forFile: u.path)))
          }
        }
      }
    }
  }
}
extension Store {
  func catalog(locked: Bool) throws -> ([String], [String], [String: String], [String: TagColor]) {
    let n = locked ? 1 : 0
    let sources = try rows(
      "SELECT DISTINCT \(Self.displaySourceColumn) AS label FROM events WHERE locked=? ORDER BY label",
      [n])
    { $0.string() }
    let devices = try rows("SELECT info FROM events WHERE locked=? GROUP BY device", [n]) {
      try unpack($0.data()) as Entry
    }
    let tags = try rows(
      """
      SELECT scoped.tag, COALESCE(tagColors.color,'') FROM (
        SELECT DISTINCT tags.tag FROM tags JOIN events ON tags.event=events.id WHERE events.locked=?
      ) scoped LEFT JOIN tagColors ON tagColors.locked=? AND tagColors.tag=scoped.tag
      ORDER BY scoped.tag
      """, [n, n]
    ) { ($0.string(), TagColor(rawValue: $0.string(1))) }
    return (
      tags.map(\.0), sources, Dictionary(uniqueKeysWithValues: devices.map { ($0.device, $0.machine) }),
      Dictionary(tags.compactMap { name, color in color.map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
    )
  }
}
