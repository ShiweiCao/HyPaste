import AppKit

private final class UnrecordedCopyText: NSObject, NSPasteboardItemDataProvider {
  let value = "copy-without-history-" + uuid()
  var reads = 0

  func pasteboard(
    _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
  ) {
    reads += 1
    item.setString(value, forType: type)
  }
}

func checkCopyWithoutHistory() throws {
  let root = fm.temporaryDirectory.appendingPathComponent(uuid())
  defer { try? fm.removeItem(at: root) }
  let model = try Controller(root: root, test: true)
  let clip = model.clip, board = clip.board
  defer { board.releaseGlobally() }
  model.db.enabled = true

  var now = ProcessInfo.processInfo.systemUptime
  var posted: [pid_t] = []
  func press(
    target: pid_t? = 2, authorized: () -> Bool = { true }, focused: Bool = true,
    canPrepare: Bool = true, canPost: Bool = true
  ) -> Result<UnrecordedCopy, UnrecordedCopyFailure> {
    clip.sendUnrecordedCopy(
      to: target, ownPID: 1, authorized: authorized, isCurrent: { focused },
      prepare: { pid in
        guard canPrepare else { return nil }
        return {
          guard canPost else { return false }
          precondition(clip.unrecordedCopy != nil)
          posted.append(pid)
          return true
        }
      }, drain: { model.poll() }, now: { now })
  }
  func write(_ item: NSPasteboardItem) throws {
    board.clearContents()
    try require(board.writeObjects([item]), "copy fixture written")
  }
  func put(_ text: String) throws {
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    try write(item)
  }
  func expectFailure(
    _ result: Result<UnrecordedCopy, UnrecordedCopyFailure>, _ expected: UnrecordedCopyFailure
  ) throws {
    guard case .failure(let reason) = result else { throw Failure("copy unexpectedly sent") }
    try require(reason == expected, "copy rejected at \(expected)")
  }

  try expectFailure(press(target: nil), .noTarget)
  try expectFailure(press(target: 1), .noTarget)
  try expectFailure(press(authorized: { false }), .noPermission)
  try expectFailure(press(canPrepare: false), .unavailable)
  try expectFailure(press(focused: false), .changedTarget)
  try expectFailure(press(canPost: false), .changedTarget)
  try require(posted.isEmpty && clip.unrecordedCopy == nil, "aborted copies neither send nor arm")

  var checks = 0
  try expectFailure(press(authorized: {
    checks += 1
    return checks == 1
  }), .noPermission)
  try put("normal-before-unrecorded-copy")
  let pending = model.pendingSamples
  model.pendingSamples = 8
  try expectFailure(press(), .clipboardBusy)
  model.pendingSamples = pending
  try require(clip.changed, "a backlogged ordinary copy is left available")
  let previousCount = board.changeCount
  let first = try press().get()
  try require(clip.unrecordedCopy === first && posted == [2], "send exactly once to original PID")
  try require(board.changeCount == previousCount, "sending the command does not write the board")
  try require(clip.observeUnrecordedCopy(at: now + 1.03) == .waiting, "wait for slow response")

  let provider = UnrecordedCopyText()
  let deferred = NSPasteboardItem()
  deferred.setDataProvider(provider, forTypes: [.string])
  board.clearContents()
  try require(clip.observeUnrecordedCopy(at: now + 1.05) == .waiting, "observed first copy write")
  try write(deferred)
  let copiedCount = board.changeCount
  try require(clip.observeUnrecordedCopy(at: now + 1.16) == .waiting, "observed later copy write")
  model.poll()
  try require(clip.sample(source: "test") == nil, "direct sampling also skips an armed copy")
  try require(clip.observeUnrecordedCopy(at: now + 1.33) == .copied, "copy settles after later write")
  try require(board.changeCount == copiedCount && !clip.changed && provider.reads == 0,
    "copy observation neither reads nor mutates content")
  try require(board.string(forType: .string) == provider.value, "copied content is available to paste")
  try put("normal-after-unrecorded-copy")
  model.poll()

  now += 2
  _ = try press().get()
  let other = NSPasteboardItem()
  other.setString("own-write", forType: .string)
  try clip.write([other])
  try require(clip.observeUnrecordedCopy(at: now + 0.1) == .waiting, "own write is not a copy response")
  try require(clip.observeUnrecordedCopy(at: now + 1.21) == .timedOut, "unchanged copy times out")
  try require(clip.unrecordedCopy == nil && !clip.changed, "timeout releases suppression")
  try put("normal-after-unrecorded-copy-timeout")
  model.poll()

  now += 2
  let earlier = try press().get()
  try put("first-overlapping-unrecorded-copy")
  try expectFailure(press(canPost: false), .changedTarget)
  try require(clip.unrecordedCopy === earlier, "failed overlapping copy keeps prior suppression")
  let later = try press(target: 3).get()
  try put("second-overlapping-unrecorded-copy")
  try require(later !== earlier && clip.unrecordedCopy === later && posted == [2, 2, 2, 3],
    "overlapping copies send once each and replace prior observation")
  try require(clip.observeUnrecordedCopy(at: now + 0.01) == .waiting, "observe overlapping copy")
  for gap in [0.11, 0.21, 0.32] {
    try put("additional-copy-write-\(gap)")
    let status = clip.observeUnrecordedCopy(at: now + gap)
    try require(status == (gap == 0.32 ? .copied : .waiting), "settling cannot be extended indefinitely")
  }
  try require(!clip.changed && clip.unrecordedCopy == nil, "bursts end without a pending sample")

  try model.io.sync {
    let saved = try model.db.find().map { try model.db.payload($0).text }
    try require(Set(saved) == Set([
      "normal-before-unrecorded-copy", "normal-after-unrecorded-copy",
      "normal-after-unrecorded-copy-timeout",
    ]) && saved.count == 3, "history contains only ordinary copies")
    try require(model.db.count("SELECT count(*) FROM pending") == 3,
      "sync queue contains only ordinary copies")
  }
  print("PASS unrecorded copy / target guards / untouched payload / bursts / timeout / resumed history")
}
