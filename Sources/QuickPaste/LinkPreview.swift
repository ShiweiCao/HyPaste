import AppKit
import ImageIO

struct PreviewPolicy: Equatable {
  static let defaults = [
    "token", "access_token", "refresh_token", "id_token", "auth_token", "jwt",
    "pass", "password", "passwd", "pwd", "pin", "otp",
    "session", "session_id", "sessionid", "sid", "auth", "authorization",
    "code", "ticket", "secret", "client_secret", "key", "api_key", "apikey",
    "sign", "sig", "signature", "x-amz-signature", "x-goog-signature",
  ]
  var parseAll = false
  var keywords = defaults

  static func keyword(_ input: String) -> String? {
    // Accept pasted "token=" without persisting a possible secret value.
    let name = input.prefix { $0 != "=" }.trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "?&")).lowercased()
    guard !name.isEmpty, name.count <= 100,
      !name.contains(where: { $0.isWhitespace || "&?#".contains($0) })
    else { return nil }
    return name
  }

  func matches(_ components: URLComponents) -> Bool {
    guard !parseAll, !keywords.isEmpty, let items = components.queryItems else { return false }
    return items.contains { keywords.contains($0.name.lowercased()) }
  }
}

struct PreviewTarget: Hashable {
  let url: URL
  let siteOnly: Bool
  let video: BiliVideo?

  static func publicHost(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased(), host.contains("."), host.last?.isLetter == true,
      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.port == nil, url.user == nil, url.password == nil
    else { return false }
    return ![".localhost", ".local", ".lan", ".internal", ".home", ".arpa", ".corp", ".onion"]
      .contains(where: host.hasSuffix)
  }

  init?(_ text: String, policy: PreviewPolicy = PreviewPolicy()) {
    guard let input = URL(string: text), Self.publicHost(input),
      var components = URLComponents(url: input, resolvingAgainstBaseURL: false)
    else { return nil }
    siteOnly = policy.matches(components)
    // Fragments are client-side only. Preserve the encoded query on normal pages.
    components.fragment = nil
    if siteOnly {
      components.path = "/"
      components.query = nil
    }
    guard let target = components.url else { return nil }
    video = siteOnly ? nil : BiliVideo(target)
    url = video?.page ?? target
  }
}

// For a public video, send the ID only. Sharing parameters, referral IDs and
// playback timestamps are unnecessary for both the metadata and the cover.
struct BiliVideo: Hashable {
  let id: String
  var page: URL { URL(string: "https://www.bilibili.com/video/\(id)/")! }
  var info: URL {
    let query = id.hasPrefix("BV") ? "bvid=\(id)" : "aid=\(id.dropFirst(2))"
    return URL(string: "https://api.bilibili.com/x/web-interface/view?\(query)")!
  }

  init?(_ url: URL) {
    guard
      ["www.bilibili.com", "bilibili.com", "m.bilibili.com"].contains(url.host?.lowercased() ?? ""),
      url.path.range(
        of: #"^/video/(BV[a-zA-Z0-9]{10}|av[0-9]{1,20})/?$"#, options: .regularExpression) != nil
    else { return nil }
    id = url.lastPathComponent
  }

  struct Response: Decodable {
    struct Video: Decodable {
      struct Author: Decodable { let name: String }
      let title: String
      let pic: String?
      let owner: Author?
      let duration: Int?
      var cover: URL? {
        guard let pic, var c = URLComponents(string: pic),
          let host = c.host?.lowercased(), host.hasSuffix(".hdslb.com"),
          c.user == nil, c.password == nil, c.port == nil
        else { return nil }
        c.scheme = "https"
        return c.url
      }
      var details: String {
        var parts = ["哔哩哔哩"]
        if let author = owner?.name, !author.isEmpty { parts.append(String(author.prefix(80))) }
        if let t = duration, t > 0 {
          parts.append(
            t >= 3600
              ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
              : String(format: "%d:%02d", t / 60, t % 60))
        }
        return parts.joined(separator: " · ")
      }
    }
    let code: Int
    let data: Video?
  }
}

// A public-looking domain can still resolve to a private address. Check every
// returned address off the main thread, including hosts named by the HTML.
enum PreviewNetwork {
  static func routable(_ bytes: [UInt8]) -> Bool {
    if bytes.count == 16 {
      // Global unicast, excluding documentation, transition and special-use prefixes.
      return bytes[0] & 0xe0 == 0x20 && !bytes.starts(with: [0x20, 0x02])
        && !bytes.starts(with: [0x20, 0x01, 0x0d, 0xb8])
        && !(bytes.starts(with: [0x20, 0x01]) && bytes[2] < 2)
    }
    guard bytes.count == 4 else { return false }
    switch (bytes[0], bytes[1], bytes[2]) {
    case (0, _, _), (10, _, _), (100, 64...127, _), (127, _, _), (169, 254, _), (172, 16...31, _),
      (192, 0, 0), (192, 0, 2), (192, 168, _), (192, 88, 99), (198, 18...19, _),
      (198, 51, 100), (203, 0, 113), (224..., _, _):
      return false
    default: return true
    }
  }

  static func isPublic(_ url: URL) async -> Bool {
    guard PreviewTarget.publicHost(url), let host = url.host else { return false }
    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .utility).async {
        var first: UnsafeMutablePointer<addrinfo>?
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, nil, &hints, &first) == 0, let first else {
          continuation.resume(returning: false)
          return
        }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let info = current?.pointee {
          guard let address = UnsafeRawPointer(info.ai_addr) else {
            continuation.resume(returning: false)
            return
          }
          let bytes: [UInt8]
          if info.ai_family == AF_INET {
            bytes = withUnsafeBytes(of: address.load(as: sockaddr_in.self).sin_addr) { Array($0) }
          } else if info.ai_family == AF_INET6 {
            bytes = withUnsafeBytes(of: address.load(as: sockaddr_in6.self).sin6_addr) { Array($0) }
          } else {
            continuation.resume(returning: false)
            return
          }
          guard routable(bytes) else {
            continuation.resume(returning: false)
            return
          }
          current = info.ai_next
        }
        continuation.resume(returning: true)
      }
    }
  }
}

struct LinkMetadata {
  var title: String
  var cover: URL?
  var icon: URL?

  init(html: Data, base: URL) throws {
    // The HTML tidier otherwise guesses Latin-1 even for a valid UTF-8 head.
    var source = html
    if String(data: html, encoding: .utf8) != nil {
      let declaration = Data(
        "<meta http-equiv='content-type' content='text/html; charset=utf-8'>".utf8)
      source = declaration + html
    }
    let doc = try XMLDocument(
      data: source, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
    var tags = [String: String]()
    for case let element as XMLElement in try doc.nodes(forXPath: "//head/meta") {
      let name = element.attribute(forName: "property") ?? element.attribute(forName: "name")
      if let key = name?.stringValue?.lowercased(),
        let value = element.attribute(forName: "content")?.stringValue, tags[key] == nil
      {
        tags[key] = value
      }
    }
    let fallback = try doc.nodes(forXPath: "//head/title").first?.stringValue
    let raw = tags["og:title"] ?? tags["twitter:title"] ?? fallback ?? ""
    title = String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(280))
    func asset(_ path: String?) -> URL? {
      guard let path, !path.isEmpty, let url = URL(string: path, relativeTo: base)?.absoluteURL,
        PreviewTarget.publicHost(url),
        url.scheme == "https" || (base.scheme == "http" && base.host == url.host)
      else { return nil }
      return url
    }
    cover = asset(
      tags["og:image:secure_url"] ?? tags["og:image"] ?? tags["twitter:image"]
        ?? tags["twitter:image:src"])
    for case let element as XMLElement in try doc.nodes(forXPath: "//head/link") {
      let rel = element.attribute(forName: "rel")?.stringValue?.lowercased() ?? ""
      if rel.split(separator: " ").contains("icon") || rel == "apple-touch-icon",
        let image = asset(element.attribute(forName: "href")?.stringValue)
      {
        icon = image
        break
      }
    }
    if icon == nil { icon = asset("/favicon.ico") }
  }
}

struct LinkArtwork: Codable {
  let title: String
  let siteOnly: Bool
  let cover: Data?
  let icon: Data?
  var videoDetails: String?

  static func thumbnail(_ data: Data, dimension: Int) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: dimension,
        ] as CFDictionary)
    else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(
      using: dimension > 96 ? .jpeg : .png, properties: [.compressionFactor: 0.84])
  }
}

// Each preview uses an ephemeral session. Do not follow a login redirect.
private final class PreviewSession: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    completionHandler(
      challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
  }
}

enum WebPreview {
  static func fetch(_ target: PreviewTarget, fixture: Bool = false) async throws -> LinkArtwork {
    let config = URLSessionConfiguration.ephemeral
    if fixture { config.protocolClasses = [PreviewFixture.self] }
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 5
    config.timeoutIntervalForResource = 8
    let session = URLSession(configuration: config, delegate: PreviewSession(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    enum Content { case html, image, json }
    @Sendable func data(_ url: URL, content: Content, limit: Int) async throws -> Data {
      try Task.checkCancellation()
      if !fixture {
        guard await PreviewNetwork.isPublic(url) else { throw Failure("仅预览公开站点") }
        try Task.checkCancellation()
      }
      let (stream, response) = try await session.bytes(from: url)
      defer { stream.task.cancel() }
      guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
        let mime = http.mimeType
      else { throw Failure("站点未提供公开预览，原链接仍可粘贴") }
      switch content {
      case .image where mime.hasPrefix("image/"),
        .html where ["text/html", "application/xhtml+xml"].contains(mime),
        .json where mime == "application/json":
        break
      default: throw Failure("预览内容格式不匹配")
      }
      if content != .html && response.expectedContentLength > limit { throw Failure("预览内容过大") }
      var result = Data()
      for try await byte in stream {
        if result.count >= limit {
          if content != .html { throw Failure("预览内容过大") }
          break
        }
        result.append(byte)
        if content == .html && byte == 62 && result.suffix(7).elementsEqual("</head>".utf8) {
          break
        }
      }
      return result
    }
    @Sendable func picture(_ url: URL?, dimension: Int) async -> Data? {
      guard let url, !target.siteOnly || url.host == target.url.host,
        let bytes = try? await data(
          url, content: .image, limit: dimension > 96 ? 3 * MiB : 384 * 1024)
      else { return nil }
      return LinkArtwork.thumbnail(bytes, dimension: dimension)
    }
    var videoArt: LinkArtwork?
    if let video = target.video,
      let bytes = try? await data(video.info, content: .json, limit: 512 * 1024),
      let response = try? JSONDecoder().decode(BiliVideo.Response.self, from: bytes),
      response.code == 0, let info = response.data, !info.title.isEmpty
    {
      let art = await LinkArtwork(
        title: String(info.title.prefix(280)), siteOnly: false,
        cover: picture(info.cover, dimension: 800), icon: nil, videoDetails: info.details)
      if art.cover != nil { return art }
      videoArt = art
    }
    try Task.checkCancellation()
    let meta: LinkMetadata
    do {
      let html = try await data(target.url, content: .html, limit: 512 * 1024)
      meta = try LinkMetadata(html: html, base: target.url)
    } catch {
      if let videoArt { return videoArt }
      // Login redirects frequently have no public HTML, but may still offer a site icon.
      guard target.siteOnly,
        let icon = await picture(
          URL(string: "/favicon.ico", relativeTo: target.url)?.absoluteURL, dimension: 96)
      else { throw error }
      return LinkArtwork(title: "", siteOnly: true, cover: nil, icon: icon)
    }
    async let cover = picture(meta.cover, dimension: 800)
    async let icon = picture(meta.icon, dimension: 96)
    let art = await LinkArtwork(
      title: videoArt?.title ?? meta.title, siteOnly: target.siteOnly, cover: cover, icon: icon,
      videoDetails: videoArt?.videoDetails)
    if target.video != nil && art.title.isEmpty && art.cover == nil { throw Failure("暂无视频信息") }
    guard !art.title.isEmpty || art.icon != nil || art.cover != nil else {
      throw Failure("网页未提供标题或图片")
    }
    return art
  }
}

extension Store {
  func linkArt(_ id: String) throws -> LinkArtwork? {
    try rows("SELECT data FROM linkCache WHERE id=?", [id]) { try unpack($0.data()) as LinkArtwork }
      .first
  }
  // Re-evaluate previously cached homepages and previously allowed full pages
  // against the current policy, using the entire URL rather than its 640-character excerpt.
  func cachedPreview(_ entry: Entry, policy: PreviewPolicy) throws -> LinkArtwork? {
    guard let art = try linkArt(entry.id),
      let target = PreviewTarget(try payload(entry).text, policy: policy),
      art.siteOnly == target.siteOnly
    else { return nil }
    if target.video != nil && art.title.isEmpty && art.cover == nil { return nil }
    return art
  }

  func cacheLink(_ artwork: LinkArtwork, for entry: Entry) throws {
    try transaction {
      guard let current = try get(entry.id), current.kind == .link, current.hash == entry.hash,
        current.locked == entry.locked
      else { throw Failure("链接已变更或移除") }
      let bytes = try pack(artwork)
      try run(
        "INSERT OR REPLACE INTO linkCache VALUES(?,?,?,?)",
        [entry.id, Date().timeIntervalSince1970, artwork.title.lowercased(), bytes])
      try exec(
        """
          DELETE FROM linkCache WHERE id IN (
            SELECT id FROM (
              SELECT id, row_number() OVER (ORDER BY stamp DESC) n,
                sum(length(data)) OVER (ORDER BY stamp DESC) total FROM linkCache
            ) WHERE n>128 OR total>16777216
          )
        """)
    }
  }
}

// Cards, list detail and the Space preview can show the same link at once.
// Share a job per sanitized URL and keep at most two page loads in flight.
final class LinkPreviews: ObservableObject {
  enum State: Equatable { case loading, ready, failed, cancelled }
  @Published private(set) var states = [String: State]()
  private var entries = [PreviewTarget: [Entry]]()
  private var queue = [PreviewTarget]()
  private var active = [PreviewTarget: Task<Void, Never>]()
  private var retryAfter = [String: Date]()

  func resetPolicy() {
    cancel()
    retryAfter.removeAll()
  }

  func cancel() {
    for task in active.values { task.cancel() }
    active.removeAll()
    entries.removeAll()
    queue.removeAll()
    states.removeAll()
  }

  func cancel(_ id: String, model: Controller) {
    guard states[id] == .loading else { return }
    states[id] = .cancelled
    guard let target = entries.first(where: { $0.value.contains { $0.id == id } })?.key else {
      return
    }
    entries[target]?.removeAll { $0.id == id }
    if entries[target]?.isEmpty == true {
      entries[target] = nil
      queue.removeAll { $0 == target }
      active.removeValue(forKey: target)?.cancel()
      pump(model)
    }
  }

  func enqueue(_ target: PreviewTarget, entry: Entry, model: Controller, automatic: Bool) {
    let id = entry.id
    guard states[id] != .loading else { return }
    if automatic {
      guard states[id] == nil, model.autoPreview else { return }
      if let until = retryAfter[id], until > Date() {
        states[id] = .failed
        return
      }
    }
    states[id] = .loading
    if entries[target] == nil { queue.append(target) }
    entries[target, default: []].append(entry)
    pump(model)
  }

  private func pump(_ model: Controller) {
    while active.count < 2, !queue.isEmpty {
      let target = queue.removeFirst()
      active[target] = Task { @MainActor in
        defer {
          if !Task.isCancelled {
            active[target] = nil
            entries[target] = nil
            pump(model)
          }
        }
        do {
          let art = try await WebPreview.fetch(target, fixture: model.test)
          try Task.checkCancellation()
          while let entry = entries[target]?.first {
            if model.canAccess(entry) {
              do {
                try await model.savePreview(art, for: entry)
                try Task.checkCancellation()
                if states[entry.id] == .loading {
                  states[entry.id] = .ready
                  retryAfter[entry.id] = nil
                }
              } catch {
                try Task.checkCancellation()
                if states[entry.id] == .loading { states[entry.id] = .failed }
              }
            }
            entries[target]?.removeAll { $0.id == entry.id }
          }
        } catch {
          guard !Task.isCancelled else { return }
          if retryAfter.count > 256 { retryAfter.removeAll() }
          for entry in entries[target] ?? [] {
            retryAfter[entry.id] = Date().addingTimeInterval(300)
            states[entry.id] = .failed
          }
        }
      }
    }
  }
}

extension Controller {
  var previewPolicy: PreviewPolicy {
    get {
      PreviewPolicy(
        parseAll: prefs.bool(forKey: "previewAllLinks"),
        keywords: prefs.stringArray(forKey: "previewKeywords") ?? PreviewPolicy.defaults)
    }
    set {
      prefs.set(newValue.parseAll, forKey: "previewAllLinks")
      prefs.set(newValue.keywords, forKey: "previewKeywords")
      links.resetPolicy()
      objectWillChange.send()
    }
  }

  var autoPreview: Bool {
    get { prefs.object(forKey: "autoPreview") as? Bool ?? true }
    set {
      prefs.set(newValue, forKey: "autoPreview")
      if !newValue { links.cancel() }
      objectWillChange.send()
    }
  }

  func savePreview(_ art: LinkArtwork, for e: Entry) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      perform { continuation.resume(with: Result { try self.db.cacheLink(art, for: e) }) }
    }
  }

  func loadLink(_ e: Entry, automatic: Bool = false) {
    guard e.kind == .link, !automatic || (autoPreview && links.states[e.id] == nil) else { return }
    // Entry.preview is truncated. Always classify the original, including late query parameters.
    read(e) { payload in
      guard self.panel.isVisible, !self.settings, self.items.contains(e) || self.preview == e,
        let target = PreviewTarget(payload.text, policy: self.previewPolicy)
      else { return }
      self.links.enqueue(target, entry: e, model: self, automatic: automatic)
    }
  }
}
