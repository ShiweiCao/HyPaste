import AppKit

func require(_ ok: Bool, _ name: String) throws { if !ok { throw Failure("FAIL " + name) } }
func stats(_ name: String, _ values: [Double]) {
  let v = values.sorted()
  print(
    name, "ms median", String(format: "%.3f", v[v.count / 2]), "p95",
    String(format: "%.3f", v[min(v.count - 1, Int(Double(v.count) * 0.95))]))
}
func regression() throws {
  try checkLinkPolicy()
  try require(
    Recipient.nextStep(destination: 2, front: 1, own: 1, active: false, sameWindow: nil)
      == .activate, "restore original application")
  try require(
    Recipient.nextStep(destination: 2, front: 2, own: 1, active: true, sameWindow: nil) == .wait,
    "wait for focused window")
  try require(
    Recipient.nextStep(destination: 2, front: 2, own: 1, active: true, sameWindow: true) == .send,
    "paste ready")
  try require(
    Recipient.nextStep(destination: 2, front: 2, own: 1, active: true, sameWindow: false) == .stop,
    "changed window")
  try require(
    Recipient.nextStep(destination: 2, front: 3, own: 1, active: false, sameWindow: false) == .stop,
    "changed application")
  print("PASS paste focus state decisions / stop on changed window or app")
  let root = try directory(fm.temporaryDirectory.appendingPathComponent(uuid()))
  defer { try? fm.removeItem(at: root) }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let clip = Clipboard(board)
  func put(_ text: String, _ hidden: Bool = false) {
    board.clearContents()
    let i = NSPasteboardItem()
    i.setString(text, forType: .string)
    if hidden { i.setString("1", forType: .init("org.nspasteboard.ConcealedType")) }
    board.writeObjects([i])
  }
  put("secret-888", true)
  try require(clip.sample(source: "x") == nil, "sensitive")
  clip.paused = true
  put("ignored")
  clip.paused = false
  try require(clip.sample(source: "x") == nil, "resume")
  clip.excluded = ["x"]
  put("ignored")
  try require(clip.sample(source: "x") == nil, "excluded")
  clip.skipCodes = true
  put("123456")
  try require(clip.sample(source: "y") == nil, "OTP")
  for _ in 0..<2 {
    put("中文")
    let snap = clip.sample(source: "y")
    try require(snap?.value.text == "中文", "repeat")
    try clip.write(snap!.value.output(Entry(), mode: "", in: root))
    try require(clip.sample(source: "y") == nil, "own")
  }
  let rich = NSAttributedString(string: "富文本", attributes: [.foregroundColor: NSColor.red])
  board.clearContents()
  board.writeObjects([rich])
  let rt = clip.sample(source: "y")!.value
  try clip.write(rt.output(Entry(kind: .rich), mode: "", in: root))
  try require(board.data(forType: .rtf) == rt.rtf && rt.rtf != nil, "rich")
  try clip.write(rt.output(Entry(kind: .rich), mode: "纯文本", in: root))
  try require(board.data(forType: .rtf) == nil && board.string(forType: .string) == "富文本", "plain")
  let img = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { r in
    NSColor.blue.setFill()
    r.fill()
    return true
  }
  board.clearContents()
  board.writeObjects([img])
  let pic = clip.sample(source: "y")!.value
  try clip.write(pic.output(Entry(kind: .image), mode: "", in: root))
  try require(NSImage(pasteboard: board) != nil, "picture")
  try require(
    Swatch("#66F")?.output("HSL") == "hsl(240, 100%, 70%)"
      && Swatch("#66F")?.output("原始") == "#66F", "HSL")
  try require(
    Swatch("123456") == nil && Swatch("rgb(300, 0, 2)") == nil
      && Swatch("#66f8")?.output("RGB").hasPrefix("rgba") == true
      && Swatch("hsl(240, 100%, 70%)")?.output("HEX") == "#6666FF", "colors")
  try require(Payload(text: "// Swift\nlet x = 1").kind == .code, "code type")
  try require(Payload(text: "https://example.invalid/").kind == .link, "link type")
  var missed = 0
  for i in 0..<20 {
    put("first-\(i)")
    put("second-\(i)")
    if clip.sample(source: "y")?.value.text == "second-\(i)" { missed += 1 }
  }
  print("burst 40 writes / 20 samples: overwritten before poll", missed)
  try require(missed == 20, "polling boundary")
  let isolated = try Store(root.appendingPathComponent("privacy"))
  let sentinel = "hidden-" + uuid()
  for flag in [false, true] {
    isolated.enabled = flag
    put(sentinel, true)
    if let snapshot = clip.sample(source: "y") { try isolated.save(snapshot.payload()) }
    try require(
      isolated.find(Filter(query: sentinel)).isEmpty
        && isolated.count("SELECT count(*) FROM pending") == 0, "privacy before persistence")
  }
  for case let url as URL in fm.enumerator(at: isolated.root, includingPropertiesForKeys: nil)! {
    if let bytes = try? Data(contentsOf: url) {
      try require(bytes.range(of: Data(sentinel.utf8)) == nil, "no filtered bytes")
    }
  }
  print("PASS privacy / independent pasteboard / representations / colors")
  let f = root.appendingPathComponent("file.dat")
  let m = root.appendingPathComponent("moved.dat")
  try Data("a".utf8).write(to: f)
  board.clearContents()
  board.writeObjects([f as NSURL, root as NSURL])
  let group = clip.sample(source: "y")!.payload()
  try require(group.files.count == 2 && group.files[1].folder, "file group")
  try clip.write(group.output(Entry(kind: .files), mode: "", in: root))
  try require(board.pasteboardItems?.count == 2 && clip.sample(source: "y") == nil, "file write")
  try fm.moveItem(at: f, to: m)
  try Data("b".utf8).write(to: f)
  let resolved = try? group.files[0].resolve()
  print("rename resolved", resolved?.lastPathComponent == m.lastPathComponent)
  try require(
    resolved?.lastPathComponent == m.lastPathComponent
      && (try? Data(contentsOf: resolved!)) == Data("a".utf8), "replacement never sent")
  let path = root.appendingPathComponent("a")
  let a = try Store(path)
  let b = try Store(root.appendingPathComponent("b"))
  let local = try a.save(group)
  try a.remove([local.id])
  try require(fm.fileExists(atPath: m.path), "source intact")
  let cloud = try directory(root.appendingPathComponent("sync"))
  let key = Vault.generate()
  let drive = try Drive(folder: cloud, secret: key, create: true)
  try require((try? Drive(folder: cloud, secret: Vault.generate())) == nil, "bad key")
  let other = try Drive(folder: cloud, secret: Data(base64Encoded: key.base64EncodedString())!)
  try a.save(Payload(text: "while off"))
  try drive.sync(a)
  try other.sync(b)
  a.enabled = true
  let aa = try a.save(Payload(text: "AA123"), info: Entry(time: Date(timeIntervalSince1970: 100)))
  try a.save(Payload(text: "Q8WK2P"), info: Entry(time: Date(timeIntervalSince1970: 101)))
  try drive.sync(a)
  try other.sync(b)
  try require(b.find().isEmpty, "receiver off")
  a.enabled = false
  b.enabled = true
  try a.save(Payload(text: "while off"))
  let bb = try b.save(Payload(text: "AA123"), info: Entry(time: Date(timeIntervalSince1970: 200)))
  try b.save(Payload(text: "18A"), info: Entry(time: Date(timeIntervalSince1970: 201)))
  try other.sync(b)
  try drive.sync(a)
  try require(a.get(bb.id) == nil, "sender off")
  a.enabled = true
  try drive.sync(a)
  try other.sync(b)
  try require(b.find().count == 4, "no backfill")
  for url in try fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil) {
    try require(Data(contentsOf: url).range(of: Data("AA123".utf8)) == nil, "encrypted")
  }
  let old = Change(id: aa.id, entry: aa, payload: Payload(text: "AA123"))
  var left = try a.get(aa.id)!
  var right = try b.get(aa.id)!
  left.title = "Left"
  right.title = "Right"
  try a.save(a.payload(left), info: left, edit: true)
  try b.save(b.payload(right), info: right, edit: true)
  try drive.sync(a)
  try other.sync(b)
  try drive.sync(a)
  try require(a.get(aa.id)?.title == b.get(aa.id)?.title, "conflict")
  try b.remove([aa.id])
  try other.sync(b)
  try drive.sync(a)
  try a.apply(old)
  try a.apply(old)
  try require(a.get(aa.id) == nil, "delete dominates")
  let copy = try Payload(files: [FileRef(m)]).copied()
  let copied = try a.save(copy, sendFile: true)
  try drive.sync(a)
  try other.sync(b)
  let remoteCopy = try b.get(copied.id)!
  try require(b.payload(remoteCopy).copies.first?.data == Data("a".utf8), "sync copy")
  let privateHit = try a.save(Payload(text: "privateToken"), info: Entry(locked: true))
  try require(a.find(Filter(query: "privateToken")).isEmpty, "private hidden")
  try require(a.find(Filter(privateOnly: true)).first?.id == privateHit.id, "private visible")
  try a.save(Payload(files: [FileRef(m)]))
  try require(a.count("SELECT count(*) FROM pending") == 0, "no references or private upload")
  let tagged = try a.save(Payload(text: "red"), info: Entry(tags: ["颜色", "设计"]))
  try require(a.find(Filter(tag: "设计")).map(\.id) == [tagged.id], "tag")
  let restarted = try Store(path)
  restarted.enabled = true
  try require(restarted.count("SELECT count(*) FROM pending") == 1, "durable pending")
  try drive.sync(restarted, active: { false })
  try require(restarted.count("SELECT count(*) FROM pending") == 1, "cancel")
  try drive.sync(restarted)
  try other.sync(b)
  try require(b.get(tagged.id) != nil, "retry")
  try b.trim(days: 1, bytes: 1)
  try require(
    b.get(copied.id) != nil && b.count("SELECT count(*) FROM pending") == 0, "local expiry")
  let broken = cloud.appendingPathComponent(uuid() + ".qtc")
  try Data("test".utf8).write(to: broken)
  try require((try? drive.sync(a)) == nil, "bad batch")
  try fm.removeItem(at: broken)
  for url in try fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil) {
    try require(Data(contentsOf: url).range(of: Data("privateToken".utf8)) == nil, "private marker")
  }
  print(
    "PASS restart / cancellation / malformed batch / tags / private scope / attachment / local eviction"
  )
  print(
    "PASS file identity / pairing / four switch combinations / encrypted incremental sync / conflict / tombstones"
  )
  let perf = try Store(root.appendingPathComponent("perf"))
  let sparse = root.appendingPathComponent("large.bin")
  try Data().write(to: sparse)
  let handle = try FileHandle(forWritingTo: sparse)
  try handle.truncate(atOffset: UInt64(2) * 1024 * 1024 * 1024)
  try handle.close()
  let largeRef = Payload(files: [FileRef(sparse)])
  try require(pack(largeRef).count < 32000, "large reference")
  let shot = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let synthetic = Payload(image: shot.tiffRepresentation!)
  for (name, p) in [
    ("long 12k", Payload(text: String(repeating: "记录AB", count: 3000))), ("image 1080p", synthetic),
    ("files", group), ("2 GiB reference", largeRef),
  ] {
    var ms = [Double]()
    for _ in 0..<20 {
      let start = CFAbsoluteTimeGetCurrent()
      try perf.save(p)
      ms.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
    }
    stats(name + " save", ms)
  }
  try require(perf.find(Filter(query: "large.bin")).count == 20, "file name")
  let hist = root.appendingPathComponent("history")
  do {
    let store = try Store(hist)
    var durations = [Double]()
    for i in 0..<10000 {
      let start = CFAbsoluteTimeGetCurrent()
      let text =
        [123: "AA123", 124: "Q8WK2P", 9732: "AA123", 9733: "18A", 9821: "中文混合Dev_420.swift"][i]
        ?? "generated \(i)"
      let info = Entry(time: Date(timeIntervalSince1970: Double(i)), tags: i == 471 ? ["灵感"] : [])
      try store.save(Payload(text: text), info: info)
      durations.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
    }
    stats("store save", durations)
    try require(store.count("SELECT count(*) FROM objects") == 9999, "dedup")
    if store.fts { try store.exec("INSERT INTO search(search) VALUES('rebuild')") }
    print("fts5 trigram", store.fts)
  }
  let again = try Store(hist)
  let hits = try again.find(Filter(query: "AA123"))
  let all = try again.find()
  try require(hits.count == 2 && hits[0].id != hits[1].id && all.count == 10000, "restart")
  for (idx, hit) in hits.enumerated() {
    let i = all.firstIndex(of: hit)!
    try require(all[i - 1].preview == (idx == 0 ? "18A" : "Q8WK2P"), "locate")
  }
  var durations = [Double]()
  for _ in 0..<20 {
    for query in ["文", "混合", "Dev_420", ".swift", "灵感", "AA123"] {
      let start = CFAbsoluteTimeGetCurrent()
      let results = try again.find(Filter(query: query))
      try require(results.count == (query == "AA123" ? 2 : 1), "search " + query)
      durations.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
    }
  }
  stats("10k search", durations)
  print("PASS 10k history / duplicate events / restart / rebuild / AA123 neighbors")
}

// Synthetic transport for the preview pipeline; all requests stay in-process.
final class PreviewFixture: URLProtocol {
  private static let lock = NSLock()
  private static var requests = [String]()
  static var observed: [String] { lock.withLock { requests } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url,
      url.host == "studio.invalid"
        || url.absoluteString == "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD"
        || url.absoluteString == "https://i0.hdslb.com/mock/cover.png"
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    let bytes: Data
    let mime: String
    Self.lock.withLock { Self.requests.append(url.absoluteString) }
    if url.host == "api.bilibili.com" {
      mime = "application/json"
      bytes = Data(
        #"{"code":0,"data":{"title":"从零开始绘制一幅风景插画","owner":{"name":"画室"},"duration":754,"pic":"http://i0.hdslb.com/mock/cover.png"}}"#
          .utf8)
    } else if url.absoluteString == "https://studio.invalid/" {
      mime = "text/html"
      bytes = Data(
        "<html><head><title>Studio 首页</title><link rel='icon' href='/brand.png'></head></html>".utf8
      )
    } else if url.path == "/journal" {
      mime = "text/html"
      bytes = Data(
        """
        <html><head><title>Untitled</title>
        <meta property="og:title" content="Studio · 设计周刊">
        <meta content="/cover.png" property="og:image"><link rel="icon" href="/brand.png">
        </head><body>fixture</body></html>
        """.utf8)
    } else {
      let isIcon = url.path == "/brand.png"
      let w = isIcon ? 64 : 640
      let h = isIcon ? 64 : 320
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
      }
      fill(0.18, 0.23, 0.58)
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      if isIcon {
        fill(1, 0.72, 0.42)
        ctx.fillEllipse(in: CGRect(x: 12, y: 12, width: 40, height: 40))
      } else {
        fill(0.67, 0.78, 0.98)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        fill(1, 0.76, 0.41)
        ctx.fillEllipse(in: CGRect(x: 145, y: 75, width: 218, height: 218))
        for i in 0..<4 {
          let t = CGFloat(i)
          fill(0.43 - 0.11 * t, 0.55 - 0.10 * t, 0.90 - 0.12 * t)
          ctx.fillEllipse(
            in: CGRect(x: i % 2 == 0 ? 90 : -320, y: -442 - t * 57, width: 960, height: 660))
        }
      }
      mime = "image/png"
      bytes = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(
        using: .png, properties: [:])!
    }
    let response = HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": mime])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: bytes)
    client?.urlProtocolDidFinishLoading(self)
  }
}

func checkLinkPolicy() throws {
  try require(
    Delegate.opensMenu(.rightMouseUp, modifiers: [])
      && Delegate.opensMenu(.leftMouseUp, modifiers: .control)
      && !Delegate.opensMenu(.leftMouseUp, modifiers: []), "status item clicks")
  for input in [
    "file:///tmp/foo", "http://localhost", "http://192.168.1.2/path", "https://127.0.0.1",
    "https://name:pw@studio.invalid", "https://box.local",
  ] {
    try require(PreviewTarget(input) == nil, "blocked address")
  }
  for bytes: [UInt8] in [
    [127, 0, 0, 1], [10, 1, 2, 3], [172, 16, 2, 3], [192, 168, 1, 2], [169, 254, 1, 1],
    Array(repeating: 0, count: 15) + [1], [0xfc] + Array(repeating: 0, count: 15),
  ] {
    try require(!PreviewNetwork.routable(bytes), "blocked DNS result")
  }
  try require(PreviewNetwork.routable([8, 8, 8, 8]), "public DNS result")
  let base = "https://studio.invalid"
  for path in [
    "/accountSummary", "/login", "/auth/callback", "/reset", "/invite/hello",
    "/news?passenger=1&q=token", "/events?tracking=0&title=hello%20there", "/%6cogin",
  ] {
    try require(
      PreviewTarget(base + path)?.url.absoluteString == base + path, "normal link preserved")
  }
  for query in [
    "token=abc", "key=abc", "PASS=123", "q=2&%74oken=hello", "session_id=", "access_token=test#abc",
  ] {
    try require(
      PreviewTarget(base + "/article?" + query)?.url.absoluteString == base + "/", "sensitive name")
  }
  for name in PreviewPolicy.defaults {
    try require(
      PreviewTarget(base + "/watch?v=1&" + name + "=test")?.siteOnly == true,
      "default filter " + name)
  }
  try require(
    PreviewTarget(base + "/post?pass=1", policy: PreviewPolicy(keywords: []))?.siteOnly == false,
    "empty list")
  let custom = PreviewPolicy(keywords: ["invite"])
  try require(
    PreviewTarget(base + "/login?token=test", policy: custom)?.siteOnly == false, "deleted keyword")
  try require(
    PreviewTarget(base + "/foo?InvitE=ok", policy: custom)?.siteOnly == true, "custom keyword")
  try require(PreviewPolicy.keyword("  Token=private ") == "token", "ignore keyword value")
  try require(
    PreviewTarget(base + "/foo?pass=123#abc", policy: PreviewPolicy(parseAll: true))?.url
      .absoluteString == base + "/foo?pass=123", "all pages")
  try require(
    PreviewTarget("http://127.0.0.1/?pass=1", policy: PreviewPolicy(parseAll: true)) == nil,
    "still blocks local hosts")
  try require(
    PreviewTarget("https://m.bilibili.com/video/av12345/?from=1")?.video?.info.query == "aid=12345",
    "mobile video")
  let video = "https://www.bilibili.com/video/BV1xx411c7mD/"
  try require(
    PreviewTarget(video + "?trackid=1&spm_id_from=3")?.url.absoluteString == video,
    "video without tracking")
  try require(
    PreviewTarget(video + "?token=secret")?.video == nil, "no metadata request for sensitive video")
  try require(
    PreviewTarget("https://www.bilibili.com.fake.invalid/video/av12345")?.video == nil,
    "exact video host")
  let root = try directory(fm.temporaryDirectory.appendingPathComponent(uuid()))
  defer { try? fm.removeItem(at: root) }
  let db = try Store(root)
  db.enabled = true
  let original = "https://studio.invalid/journal"
  let entry = try db.save(Payload(text: original), info: Entry(title: "我的收藏"))
  let art = LinkArtwork(title: "示例站点", siteOnly: false, cover: nil, icon: nil)
  try db.cacheLink(art, for: entry)
  let reopened = try Store(root)
  try require(reopened.find(Filter(query: "示例站")).first == entry, "preview search")
  try require(
    reopened.linkArt(entry.id)?.title == art.title && reopened.payload(entry).text == original,
    "cached without altering original")
  try require(
    db.count("SELECT count(*) FROM pending") == 1 && db.get(entry.id) == entry,
    "no new event or sync")
  try db.remove([entry.id])
  try require(db.linkArt(entry.id) == nil, "delete cache")
  print("PASS click routing / safe preview targets / local cache / search / original preserved")
}
