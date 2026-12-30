import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
struct SQLRow {
  let s: OpaquePointer
  func string(_ i: Int32 = 0) -> String { String(cString: sqlite3_column_text(s, i)) }
  func fullText(_ i: Int32) -> String {
    guard let bytes = sqlite3_column_text(s, i) else { return "" }
    let buffer = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(s, i)))
    return String(decoding: buffer, as: UTF8.self)
  }
  func data(_ i: Int32 = 0) -> Data {
    Data(bytes: sqlite3_column_blob(s, i)!, count: Int(sqlite3_column_bytes(s, i)))
  }
  func int(_ i: Int32 = 0) -> Int { Int(sqlite3_column_int64(s, i)) }
}
struct Change: Codable {
  var operation = uuid()
  var id: String
  var entry: Entry?
  var payload: Payload?
}

// Use from one serial queue. A transaction commits the event, index and pending change together.
final class Store {
  static let displaySourceColumn = """
    CASE WHEN source COLLATE NOCASE IN ('\(EntrySource.loginWindow)', '\(EntrySource.loginWindowBundle)')
    THEN '\(EntrySource.unknown)' ELSE source END
    """
  let root: URL
  var db: OpaquePointer?
  var device = ""
  var enabled = false
  var images = true
  var fts = false
  var machine = Host.current().localizedName ?? "Mac"
  init(_ url: URL) throws {
    root = try directory(url)
    guard
      sqlite3_open_v2(
        root.appendingPathComponent("History.sqlite").path, &db,
        SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK
    else { throw Failure("无法打开资料库") }
    sqlite3_busy_timeout(db, 3000)
    guard try count("PRAGMA user_version") <= 1 else { throw Failure("资料库版本较新，请更新轻贴") }
    try exec(
      """
      PRAGMA journal_mode=WAL;
      PRAGMA secure_delete=ON;
      PRAGMA temp_store=MEMORY;
      BEGIN IMMEDIATE;
      CREATE TABLE IF NOT EXISTS state(device TEXT,seq INTEGER,clock INTEGER);
      CREATE TABLE IF NOT EXISTS objects(hash TEXT PRIMARY KEY,size INTEGER,bytes BLOB);
      CREATE TABLE IF NOT EXISTS events(id TEXT PRIMARY KEY, hash TEXT, stamp REAL, device TEXT, seq INTEGER,kind TEXT,source TEXT,star INTEGER,locked INTEGER,saved INTEGER,rank REAL,info BLOB,body TEXT);
      CREATE INDEX IF NOT EXISTS ordering ON events(stamp DESC,device DESC,seq DESC,id DESC);
      CREATE INDEX IF NOT EXISTS linked ON events(hash);
      CREATE TABLE IF NOT EXISTS tags(event TEXT,tag TEXT,PRIMARY KEY(event,tag));
      CREATE TABLE IF NOT EXISTS tagColors(locked INTEGER,tag TEXT,color TEXT,PRIMARY KEY(locked,tag));
      CREATE TRIGGER IF NOT EXISTS clearTags AFTER DELETE ON events BEGIN DELETE FROM tags WHERE event=old.id; END;
      CREATE TABLE IF NOT EXISTS linkCache(id TEXT PRIMARY KEY, stamp REAL, title TEXT, data BLOB);
      CREATE TABLE IF NOT EXISTS tomb(id TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS seen(op TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS pending(op TEXT PRIMARY KEY,id TEXT,value BLOB);
      PRAGMA user_version=1;
      COMMIT;
      """)
    try run("INSERT INTO state SELECT ?,0,0 WHERE NOT EXISTS (SELECT 1 FROM state)", [uuid()])
    device = try rows("SELECT device FROM state") { $0.string() }[0]
    fts =
      (try? exec(
        "CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(body,content='events',content_rowid='rowid',tokenize='trigram')"
      )) != nil
    if fts {
      try exec(
        """
        CREATE TRIGGER IF NOT EXISTS addSearch AFTER INSERT ON events BEGIN
          INSERT INTO search(rowid,body) VALUES(new.rowid,new.body); END;
        CREATE TRIGGER IF NOT EXISTS removeSearch AFTER DELETE ON events BEGIN
          INSERT INTO search(search,rowid,body) VALUES('delete',old.rowid,old.body); END;
        CREATE TRIGGER IF NOT EXISTS updateSearch AFTER UPDATE OF body ON events BEGIN
          INSERT INTO search(search,rowid,body) VALUES('delete',old.rowid,old.body);
          INSERT INTO search(rowid,body) VALUES(new.rowid,new.body); END;
        """)
    }
    _ = try directory(root.appendingPathComponent("Objects"))
  }
  deinit { sqlite3_close(db) }
  func sqlError() -> Failure { Failure("资料库操作失败（\(sqlite3_errcode(db))）") }
  func exec(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw sqlError() }
  }
  func rows<T>(_ sql: String, _ args: [Any] = [], _ read: (SQLRow) throws -> T) throws -> [T] {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
      throw sqlError()
    }
    defer { sqlite3_finalize(s) }
    for (n, value) in args.enumerated() {
      let i = Int32(n + 1)
      let result: Int32
      switch value {
      case let d as Data:
        result = d.withUnsafeBytes {
          sqlite3_bind_blob(s, i, $0.baseAddress, Int32(d.count), transient)
        }
      case let d as Double: result = sqlite3_bind_double(s, i, d)
      case let n as Int: result = sqlite3_bind_int64(s, i, Int64(n))
      case let t as String: result = sqlite3_bind_text(s, i, t, Int32(t.utf8.count), transient)
      case is NSNull: result = sqlite3_bind_null(s, i)
      default: throw Failure("无效数据")
      }
      guard result == SQLITE_OK else { throw sqlError() }
    }
    var result = [T]()
    while true {
      switch sqlite3_step(s) {
      case SQLITE_ROW: result.append(try read(SQLRow(s: s)))
      case SQLITE_DONE: return result
      default: throw sqlError()
      }
    }
  }
  func run(_ sql: String, _ args: [Any] = []) throws { _ = try rows(sql, args) { _ in 0 } }
  func count(_ sql: String, _ args: [Any] = []) throws -> Int {
    try rows(sql, args) { $0.int() }.first ?? 0
  }
  func transaction<T>(permittedBy permit: TagPermit? = nil, _ action: () throws -> T) throws -> T {
    try exec("BEGIN IMMEDIATE")
    do {
      let result = try action()
      if let permit { try permit.withAccess { try exec("COMMIT") } } else { try exec("COMMIT") }
      return result
    } catch {
      try? exec("ROLLBACK")
      throw error
    }
  }
  func object(_ hash: String) -> URL {
    root.appendingPathComponent("Objects").appendingPathComponent(hash)
  }
  func get(_ id: String) throws -> Entry? {
    try rows("SELECT info FROM events WHERE id=?", [id]) { try unpack($0.data()) as Entry }.first
  }
  func payload(_ e: Entry) throws -> Payload {
    guard
      let bytes = try rows(
        "SELECT bytes FROM objects WHERE hash=?", [e.hash],
        { row in try objectBytes(row, column: 0, hash: e.hash) }
      ).first
    else { throw Failure("记录已移除") }
    return try unpack(bytes)
  }
  private func objectBytes(_ row: SQLRow, column: Int32, hash: String) throws -> Data {
    sqlite3_column_type(row.s, column) == SQLITE_NULL
      ? try Data(contentsOf: object(hash)) : row.data(column)
  }
  func searchExcerpts(in entries: [Entry], for query: String) throws -> [String: String] {
    guard !query.isEmpty else { return [:] }
    var result: [String: String] = [:]
    var missing: [String: [String]] = [:]
    for entry in entries where [.text, .rich, .code].contains(entry.kind) {
      if let match = SearchMatch.range(in: entry.preview, query: query) {
        let leading = entry.preview[..<match.lowerBound]
        if leading.prefix(32).count == 32 || leading.contains(where: \.isNewline) {
          result[entry.id] = SearchMatch.excerpt(in: entry.preview, around: match)
        }
      } else if entry.preview.count == Entry.previewLimit {
        missing[entry.hash, default: []].append(entry.id)
      }
    }
    let hashes = Array(missing.keys)
    for start in stride(from: 0, to: hashes.count, by: 128) {
      let batch = hashes[start..<min(start + 128, hashes.count)]
      let marks = batch.map { _ in "?" }.joined(separator: ",")
      _ = try rows("SELECT hash,bytes FROM objects WHERE hash IN (\(marks))", Array(batch)) { row in
        let hash = row.string()
        if let data = try? objectBytes(row, column: 1, hash: hash),
          let payload: Payload = try? unpack(data),
          let match = SearchMatch.range(in: payload.text, query: query)
        {
          let excerpt = SearchMatch.excerpt(in: payload.text, around: match)
          for id in missing[hash] ?? [] { result[id] = excerpt }
        }
      }
    }
    return result
  }
  func write(_ e: inout Entry, _ p: Payload) throws {
    let data = try pack(p)
    e.hash = digest(data)
    e.kind = p.kind
    e.preview = String(p.body.prefix(Entry.previewLimit))
    e.details = EntryDetails.make(p, kind: e.kind)
    e.saved = !p.copies.isEmpty
    if try count("SELECT count(*) FROM objects WHERE hash=?", [e.hash]) == 0 {
      var bytes: Any = data
      if data.count > 256 * 1024 {
        try data.write(to: object(e.hash), options: .atomic)
        bytes = NSNull()
      }
      try run("INSERT INTO objects VALUES(?,?,?)", [e.hash, data.count, bytes])
    }
    let body = ([p.body, e.title, e.note, e.source, e.machine] + e.tags).joined(separator: "\n")
      .lowercased()
    try run("DELETE FROM events WHERE id=?", [e.id])
    for tag in Set(e.tags) { try run("INSERT INTO tags VALUES(?,?)", [e.id, tag]) }
    try run(
      "INSERT INTO events VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
      [
        e.id, e.hash, e.time.timeIntervalSince1970, e.device, e.seq, e.kind.rawValue, e.source,
        e.star ? 1 : 0, e.locked ? 1 : 0, e.saved ? 1 : 0, e.rank, try pack(e), body,
      ])
  }
  @discardableResult func save(
    _ p: Payload, info: Entry = Entry(), edit: Bool = false, sendFile: Bool = false,
    localOnly: Bool = false
  ) throws -> Entry {
    try transaction {
      var e = info
      if edit {
        guard let old = try get(e.id), old.version == e.version, old.author == e.author else {
          throw Failure("记录已变更，请刷新后重试")
        }
        guard !old.shared || !e.locked else { throw Failure("已同步记录不能直接设为私密") }
        e.shared = old.shared
      } else {
        try exec("UPDATE state SET seq=seq+1")
        e.id = uuid()
        e.seq = try count("SELECT seq FROM state")
        e.device = device
        e.machine = machine
        e.shared = false
      }
      try exec("UPDATE state SET clock=clock+1")
      e.version = try count("SELECT clock FROM state")
      e.author = device
      let send =
        enabled && !localOnly && !e.locked && p.files.isEmpty
        && (p.copies.isEmpty || sendFile || e.shared) && (p.image == nil || images)
        && (e.shared || !edit || sendFile)
      if send { e.shared = true }
      try write(&e, p)
      if send { try enqueue(Change(id: e.id, entry: e, payload: p)) }
      return e
    }
  }
  func enqueue(_ change: Change) throws {
    try run("DELETE FROM pending WHERE id=?", [change.id])
    try run("INSERT INTO pending VALUES(?,?,?)", [change.operation, change.id, try pack(change)])
  }
  func apply(_ c: Change) throws {
    try transaction {
      if try count("SELECT count(*) FROM seen WHERE op=?", [c.operation]) > 0 { return }
      try run("INSERT INTO seen VALUES(?)", [c.operation])
      if let remote = c.entry, let p = c.payload {
        guard remote.id == c.id, remote.shared, !remote.locked, p.files.isEmpty,
          remote.version < Int.max - 1
        else { throw Failure("同步格式无效") }
        if try count("SELECT count(*) FROM tomb WHERE id=?", [c.id]) > 0 { return }
        try run("UPDATE state SET clock=max(clock,?)", [remote.version])
        if let old = try get(c.id), (old.version, old.author) >= (remote.version, remote.author) {
          return
        }
        var e = remote
        try write(&e, p)
      } else if c.entry == nil && c.payload == nil {
        try run("INSERT OR IGNORE INTO tomb VALUES(?)", [c.id])
        try run("DELETE FROM linkCache WHERE id=?", [c.id])
        try run("DELETE FROM events WHERE id=?", [c.id])
        try run("DELETE FROM pending WHERE id=?", [c.id])
      } else {
        throw Failure("同步记录不完整")
      }
    }
  }
  func remove(_ ids: [String], automatic: Bool = false) throws {
    try transaction {
      for id in ids {
        guard let e = try get(id) else { continue }
        if automatic { try run("DELETE FROM pending WHERE id=?", [id]) }
        if !automatic && e.shared {
          try run("INSERT OR IGNORE INTO tomb VALUES(?)", [id])
          try enqueue(Change(id: id))
        }
        try run("DELETE FROM linkCache WHERE id=?", [id])
        try run("DELETE FROM events WHERE id=?", [id])
      }
    }
    try collect()
  }
  func collect() throws {
    let unused = try rows(
      "SELECT hash FROM objects WHERE NOT EXISTS (SELECT 1 FROM events WHERE events.hash=objects.hash)"
    ) { $0.string() }
    for hash in unused {
      try run("DELETE FROM objects WHERE hash=?", [hash])
      if hash.count == 64 && hash.allSatisfy(\.isHexDigit) { try? fm.removeItem(at: object(hash)) }
    }
  }
  func trim(days: Int, bytes: Int) throws {
    let cutoff = Date().addingTimeInterval(-86400 * Double(days)).timeIntervalSince1970
    var used = 0
    var seen = Set<String>()
    let expired = try rows(
      "SELECT id,stamp,events.hash,size FROM events JOIN objects USING(hash) WHERE star=0 AND saved=0 AND locked=0 ORDER BY stamp DESC"
    ) { row -> String? in
      if seen.insert(row.string(2)).inserted { used += row.int(3) }
      return used > bytes || sqlite3_column_double(row.s, 1) < cutoff ? row.string() : nil
    }.compactMap { $0 }
    try remove(expired, automatic: true)
  }
  func find(_ filter: Filter = Filter(), limit: Int = 10000, offset: Int = 0) throws -> [Entry] {
    var predicates = ["locked=?"]
    var args: [Any] = [filter.privateOnly ? 1 : 0]
    let term = filter.query.lowercased()
    if !term.isEmpty {
      var match = "instr(body,?)>0"
      if fts && term.count >= 3 && !term.contains("\0") {
        match = "rowid IN (SELECT rowid FROM search WHERE search MATCH ?) AND " + match
        args.append("\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
      }
      predicates.append("((\(match)) OR id IN (SELECT id FROM linkCache WHERE instr(title,?)>0))")
      args += [term, term]
    }
    for (key, val) in [
      ("device", filter.device), ("(\(Self.displaySourceColumn))", filter.source),
      ("kind", filter.kind?.rawValue ?? ""),
    ] where !val.isEmpty {
      predicates.append(key + "=?")
      args.append(val)
    }
    if filter.favorites { predicates.append("star=1") }
    if let day = filter.day, let span = Calendar.current.dateInterval(of: .day, for: day) {
      predicates.append("stamp>=? AND stamp<?")
      args += [span.start.timeIntervalSince1970, span.end.timeIntervalSince1970]
    }
    let order = (filter.manual ? "rank DESC," : "") + "stamp DESC,device DESC,seq DESC,id DESC"
    if !filter.tag.isEmpty {
      predicates.append("id IN (SELECT event FROM tags WHERE tag=?)")
      args.append(filter.tag)
    }
    let pages = " LIMIT \(limit) OFFSET \(offset)"
    let sql =
      "SELECT info FROM events WHERE " + predicates.joined(separator: " AND ") + " ORDER BY "
      + order + pages
    let result: [Entry] = try rows(sql, args) { try unpack($0.data()) }
    return result
  }
}
