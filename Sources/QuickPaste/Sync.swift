import CryptoKit
import Foundation
import Security

enum Vault {
  static func generate() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
  static func query(_ id: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.qingtie.v1",
      kSecAttrAccount as String: id,
    ]
  }
  static func save(_ key: Data) throws -> String {
    let id = uuid()
    var values = query(id)
    values[kSecValueData as String] = key
    values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(values as CFDictionary, nil) == errSecSuccess else {
      throw Failure("无法保存到钥匙串，已暂停同步")
    }
    return id
  }
  static func read(_ id: String) throws -> Data {
    var values = query(id)
    values[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(values as CFDictionary, &result) == errSecSuccess,
      let key = result as? Data, key.count == 32
    else { throw Failure("钥匙串密钥不可用，请重新配对") }
    return key
  }
}
protocol Transport {
  func sync(_ store: Store, active: () -> Bool) throws -> Int
}

final class Drive: NSObject, Transport, NSFilePresenter {
  let folder: URL
  let key: SymmetricKey
  var presentedItemURL: URL? { folder }
  let presentedItemOperationQueue = OperationQueue()
  var changed: (() -> Void)?
  func presentedSubitemDidAppear(at url: URL) { changed?() }
  func presentedSubitemDidChange(at url: URL) { changed?() }
  func presentedItemDidChange() { changed?() }
  private let context = Data("QingTie-1".utf8)
  private var marker: URL { folder.appendingPathComponent("QingTie.v1") }
  init(folder: URL, secret: Data, create: Bool = false) throws {
    guard secret.count == 32 else { throw Failure("配对码应为 32 字节密钥的 Base64 编码") }
    self.folder = folder
    key = SymmetricKey(data: secret)
    super.init()
    presentedItemOperationQueue.maxConcurrentOperationCount = 1
    if create {
      guard try fm.contentsOfDirectory(atPath: folder.path).allSatisfy({ $0 == ".DS_Store" }) else {
        throw Failure("请为新资料库选择空目录，已有资料库请使用配对码")
      }
      try publish(seal(context), marker)
    }
    try verify()
  }
  func seal(_ data: Data) throws -> Data {
    try AES.GCM.seal(data, using: key, authenticating: context).combined!
  }
  func open(_ data: Data) throws -> Data {
    try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context)
  }
  func verify() throws {
    guard let decrypted = try? open(read(marker)), decrypted == context else {
      throw Failure("无法验证云端目录，请检查下载状态、账户及配对码")
    }
  }
  func read(_ url: URL) throws -> Data {
    let attrs = try url.resourceValues(forKeys: [
      .ubiquitousItemDownloadingStatusKey, .fileSizeKey, .isSymbolicLinkKey,
    ])
    if attrs.ubiquitousItemDownloadingStatus == .notDownloaded {
      try fm.startDownloadingUbiquitousItem(at: url)
      throw Failure("等待 iCloud 下载，稍后刷新")
    }
    guard attrs.isSymbolicLink == false, (attrs.fileSize ?? 0) < 40 * MiB else {
      throw Failure("同步文件过大或无效")
    }
    var error: NSError?
    var value: Result<Data, Error>?
    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error)
    { u in value = Result { try Data(contentsOf: u) } }
    if let error { throw error }
    guard let value else { throw Failure("无法读取云端文件") }
    return try value.get()
  }
  func publish(_ bytes: Data, _ url: URL) throws {
    var error: NSError?
    var value: Result<Void, Error>?
    NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &error)
    { u in
      value = Result {
        let temp = u.deletingLastPathComponent().appendingPathComponent("." + uuid() + ".part")
        defer { try? fm.removeItem(at: temp) }
        try bytes.write(to: temp, options: .withoutOverwriting)
        try fm.moveItem(at: temp, to: u)
      }
    }
    if let error { throw error }
    guard let value else { throw Failure("无法发布变更") }
    try value.get()
  }
  @discardableResult func sync(_ store: Store, active: () -> Bool = { true }) throws -> Int {
    guard store.enabled && active() else { return 0 }
    try verify()
    var imported = 0
    let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    var problem: Error?
    let seen = Set(try store.rows("SELECT op FROM seen") { $0.string() })
    for url in files where url.pathExtension == "qtc" {
      guard active() else { return imported }
      let id = url.deletingPathExtension().lastPathComponent
      if seen.contains(id) { continue }
      do {
        let change: Change = try unpack(open(read(url)))
        guard change.operation == id else { throw Failure("检测到云端冲突文件，请检查") }
        if !store.images && change.payload?.image != nil { continue }
        if active() {
          try store.apply(change)
          imported += 1
        }
      } catch { problem = error }
    }
    for id in try store.rows("SELECT op FROM pending ORDER BY rowid", [], { $0.string() }) {
      guard active() else { return imported }
      let url = folder.appendingPathComponent(id + ".qtc")
      guard
        let data = try store.rows("SELECT value FROM pending WHERE op=?", [id], { $0.data() }).first
      else { continue }
      if data.count > 36 * MiB {
        problem = Failure("单条记录超过 36 MB，已跳过")
        continue
      }
      if fm.fileExists(atPath: url.path) {
        guard try open(read(url)) == data else { throw Failure("检测到同步冲突，未覆盖云端文件") }
      } else {
        let encrypted = try seal(data)
        guard active() else { return imported }
        try publish(encrypted, url)
      }
      try store.transaction {
        try store.run("INSERT OR IGNORE INTO seen VALUES(?)", [id])
        try store.run("DELETE FROM pending WHERE op=?", [id])
      }
    }
    if let problem { throw problem }
    return imported
  }
}
