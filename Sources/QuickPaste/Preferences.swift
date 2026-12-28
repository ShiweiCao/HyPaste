import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct Preferences: View {
  @ObservedObject var m: Controller
  func setting<T>(_ name: String, _ fallback: T) -> Binding<T> {
    Binding(
      get: { m.prefs.object(forKey: name) as? T ?? fallback },
      set: { v in
        m.prefs.set(v, forKey: name)
        m.objectWillChange.send()
      })
  }
  func key(_ title: String, _ name: String) -> some View {
    Picker(title, selection: setting(name, "V")) {
      ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init), id: \.self) { Text($0).tag($0) }
    }.frame(width: 140)
  }
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text("轻贴设置").font(.title2.bold())
        Spacer()
        Button("完成") { m.escape() }.buttonStyle(.borderedProminent)
      }.padding(.horizontal, 22).padding(.top, 20)
      Form {
        Section("常规") {
          HStack {
            key("唤起  ⇧⌘", "hot")
            key("队列  ⌥⌘", "next")
            Spacer()
            Toggle(
              "登录时启动",
              isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                  do {
                    if on {
                      try SMAppService.mainApp.register()
                    } else {
                      try SMAppService.mainApp.unregister()
                    }
                    m.objectWillChange.send()
                  } catch { m.hint = "无法更改登录项，请在系统设置中检查" }
                })
            ).disabled(m.test)
          }
          HStack {
            Text(Recipient.authorized ? "已启用自动粘贴" : "自动粘贴需要辅助功能权限，未授权时请手动 ⌘V")
            Spacer()
            Button("系统设置…") {
              NSWorkspace.shared.open(
                URL(
                  string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
              )
            }
          }
        }
        #if HYPASTE_RELEASE
          if let updates = m.updates {
            Section("软件更新") { UpdateSettings(updates: updates) }
          }
        #endif
        PreviewSettings(m: m)
        Section("隐私与存储") {
          HStack {
            Text("私密分组解锁时长")
            Spacer()
            Text("\(m.privateMinutes) 分钟").monospacedDigit()
            Stepper(
              "私密分组解锁时长", value: Binding(get: { m.privateMinutes }, set: { m.privateMinutes = $0 }),
              in: 1...60
            ).labelsHidden()
          }.help("从验证成功时起算，切换标签不延长时间")
          TextField("排除应用", text: setting("excluded", ""), prompt: Text("Bundle ID，以逗号分隔"))
          HStack {
            Toggle("跳过疑似验证码", isOn: setting("otp", false))
            Spacer()
            Button("暂停 5 分钟") { m.pause(5) }
            Button("暂停 30 分钟") { m.pause(30) }
            Button("恢复") { m.pause(0) }
          }
          HStack {
            TextField("保留天数", value: setting("days", 90), format: .number).frame(width: 150)
            TextField("普通内容上限 MB", value: setting("mb", 2048), format: .number).frame(width: 230)
            Spacer()
            Button("清空普通历史…", role: .destructive) { m.clearHistory() }
          }
          HStack {
            Button("导入…") { m.transfer(importing: true) }
            Button("导出选中…") { m.transfer(importing: false) }
            Button("导出普通历史…") { m.transfer(importing: false, all: true) }
          }
        }
        Section("iCloud Drive · 本机") {
          HStack {
            Text(m.syncStatus)
            Spacer()
            if m.cloud {
              Button("刷新") { m.scheduleSync(now: true) }
              Button("补传选中…") { m.uploadSelected() }
              Button("配对码…") { m.recovery() }
              Button("关闭同步") { m.disconnect() }
            } else {
              if m.prefs.data(forKey: "folder") != nil {
                Button("继续同步") { m.resumeDrive() }
                Button("配对码…") { m.recovery() }
              }
              Button("新建…") { m.connect(create: true) }
              Button("使用配对码…") { m.connect(create: false) }
            }
          }
          Toggle("同步图片", isOn: setting("images", true))
          Text("默认只同步开启后的新记录。私密内容与普通文件引用保留在本机。文件副本需单独选择，关闭同步后保留两端已有记录。").font(.callout)
            .foregroundStyle(.secondary)
        }.disabled(m.test)
      }.formStyle(.grouped)
      Text(m.hint).lineLimit(2).foregroundStyle(.indigo).padding(.bottom, 12)
    }
  }
}
struct PreviewSettings: View {
  @ObservedObject var m: Controller
  final class Editor: ObservableObject {
    @Published var input = ""
    @Published var expanded = false
  }
  @StateObject private var editor = Editor()
  private var policy: PreviewPolicy { m.previewPolicy }
  private var addition: String? {
    guard let name = PreviewPolicy.keyword(editor.input), !policy.keywords.contains(name)
    else { return nil }
    return name
  }
  private func add() {
    guard let name = addition else { return }
    m.previewPolicy.keywords.append(name)
    editor.input = ""
  }
  var body: some View {
    Section("网页预览") {
      Toggle("自动加载网页预览", isOn: Binding(get: { m.autoPreview }, set: { m.autoPreview = $0 }))
      Picker(
        "预览方式", selection: Binding(get: { policy.parseAll }, set: { m.previewPolicy.parseAll = $0 })
      ) {
        Text("按参数过滤").tag(false)
        Text("所有链接都解析").tag(true)
      }.pickerStyle(.segmented)
      if policy.parseAll {
        Label("将向网站发送完整路径和查询参数，可能包含密码、令牌或一次性验证码。", systemImage: "exclamationmark.triangle")
          .font(.callout).foregroundStyle(.orange)
      } else {
        DisclosureGroup("敏感参数名（\(policy.keywords.count)）", isExpanded: $editor.expanded) {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              TextField("参数名", text: $editor.input, prompt: Text("例如 token 或 token="))
                .labelsHidden().textFieldStyle(.roundedBorder).onSubmit(add)
              Button("添加", action: add).disabled(addition == nil)
              Button("恢复默认") { m.previewPolicy.keywords = PreviewPolicy.defaults }
                .disabled(policy.keywords == PreviewPolicy.defaults)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 6) {
              ForEach(policy.keywords, id: \.self) { key in
                HStack(spacing: 4) {
                  Text(key).font(.system(size: 12, design: .monospaced)).lineLimit(1).help(key)
                  Spacer(minLength: 0)
                  Button {
                    m.previewPolicy.keywords.removeAll { $0 == key }
                  } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                  }.buttonStyle(.plain).accessibilityLabel("移除 " + key)
                }.padding(.horizontal, 9).padding(.vertical, 5)
                  .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
              }
            }
          }.padding(.vertical, 6)
        }
        Text(
          policy.keywords.isEmpty
            ? "列表为空，所有链接都将解析。"
            : "只检查问号后的参数名，完整匹配且不区分大小写。命中任意一项时只预览站点首页。"
        )
        .font(.callout).foregroundStyle(.secondary)
      }
    }
  }
}

struct Archive: Codable { let entry: Entry, payload: Payload }

extension Controller {
  func clearHistory() {
    guard ask("清空全部非私密记录？", "包括收藏与独立副本。已同步的记录会同步删除，源文件不受影响。", ok: "清空") else { return }
    queue = []
    done = []
    bindQueue()
    perform {
      let ids = try self.db.rows("SELECT id FROM events WHERE locked=0") { $0.string() }
      try self.db.remove(ids)
      DispatchQueue.main.async {
        self.back = nil
        self.anchor = nil
        self.changed()
      }
    }
  }
  func transfer(importing: Bool, all: Bool = false) {
    if importing {
      let open = NSOpenPanel()
      guard modal({ open.runModal() }) == .OK, let url = open.url else { return }
      perform {
        let records: [Archive] = try unpack(Data(contentsOf: url))
        for x in records where x.payload.files.isEmpty && !x.entry.locked {
          var info = Entry(source: x.entry.source, time: x.entry.time)
          info.title = x.entry.title
          info.note = x.entry.note
          info.tags = x.entry.tags
          info.star = x.entry.star
          try self.db.save(x.payload, info: info, localOnly: true)
        }
        DispatchQueue.main.async {
          self.hint = "导入完成，仅保存在本机"
          self.reload()
        }
      }
    } else {
      let picks = chosen
      guard ask("导出未加密的历史？", "可能包含敏感信息。私密记录和普通文件引用不会导出，请妥善保管。") else { return }
      let save = NSSavePanel()
      save.nameFieldStringValue = "轻贴.qta"
      guard modal({ save.runModal() }) == .OK, let url = save.url else { return }
      perform {
        let rows = try all ? self.db.find(limit: Int.max) : picks
        let records = try rows.filter { !$0.locked && ($0.kind != .files || $0.saved) }.map {
          Archive(entry: $0, payload: try self.db.payload($0))
        }
        try pack(records).write(to: url, options: .atomic)
        DispatchQueue.main.async { self.hint = "已导出 \(records.count) 条" }
      }
    }
  }
  func recovery() {
    do {
      let data = try Vault.read(prefs.string(forKey: "key") ?? "")
      let field = NSTextField(string: data.base64EncodedString())
      field.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
      field.isEditable = false
      field.isSelectable = false
      _ = ask("配对与恢复码", "请安全抄录此码。它可解密整个同步目录，请勿通过剪贴板历史传递。", view: field)
    } catch { failure(error) }
  }
  func connect(create: Bool) {
    guard !test else { return }
    let pick = NSOpenPanel()
    pick.canChooseFiles = false
    pick.canChooseDirectories = true
    pick.canCreateDirectories = true
    pick.message = create ? "请选择 iCloud Drive 中专用的空子目录。仅上传开启后的新记录。" : "请选择已有轻贴目录"
    guard modal({ pick.runModal() }) == .OK, let url = pick.url else { return }
    let key: Data
    if create {
      if prefs.data(forKey: "folder") != nil {
        hint = "本资料库已绑定目录，请继续同步或使用原配对码"
        return
      }
      key = Vault.generate()
    } else {
      let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 26))
      guard ask("输入原设备配对码", view: field),
        let bytes = Data(
          base64Encoded: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
      else { return }
      key = bytes
    }
    do {
      if let old = prefs.data(forKey: "folder") {
        guard try bookmark(old).standardizedFileURL == url.standardizedFileURL else {
          throw Failure("请使用原同步目录，以免混合不同资料库")
        }
      }
      let mark = try url.bookmarkData()
      let id = try Vault.save(key)
      let connection = try Drive(folder: url, secret: key, create: create)
      prefs.set(mark, forKey: "folder")
      prefs.set(id, forKey: "key")
      activate(connection)
      if create { recovery() }
    } catch { failure(error) }
  }
  func resumeDrive() {
    guard !test, !cloud, let data = prefs.data(forKey: "folder") else { return }
    do {
      let key = try Vault.read(prefs.string(forKey: "key") ?? "")
      let url = try bookmark(data)
      activate(try Drive(folder: url, secret: key))
    } catch {
      syncStatus = "连接暂停"
      failure(error)
    }
  }
  func activate(_ connection: Drive) {
    drive = connection
    cloud = true
    prefs.set(true, forKey: "cloud")
    connection.changed = { [weak self] in DispatchQueue.main.async { self?.scheduleSync() } }
    NSFileCoordinator.addFilePresenter(connection)
    io.async { self.db.enabled = true }
    syncStatus = "已连接"
    scheduleSync(now: true)
  }
  func disconnect() {
    prefs.set(false, forKey: "cloud")
    cloud = false
    fileProgress?.cancel()
    syncEpoch += 1
    prefs.set(syncEpoch, forKey: "epoch")
    syncTask?.cancel()
    if let drive { NSFileCoordinator.removeFilePresenter(drive) }
    drive = nil
    syncStatus = "仅本机"
    io.async { self.db.enabled = false }
  }
  func scheduleSync(now: Bool = false) {
    guard cloud, let connection = drive else { return }
    syncTask?.cancel()
    let epoch = syncEpoch
    let task = DispatchWorkItem { [weak self] in
      guard let self, self.cloud, epoch == self.syncEpoch else { return }
      self.syncStatus = "同步中…"
      self.io.async {
        do {
          let added = try connection.sync(
            self.db,
            active: {
              self.prefs.bool(forKey: "cloud") && self.prefs.integer(forKey: "epoch") == epoch
            })
          DispatchQueue.main.async {
            guard self.cloud, self.syncEpoch == epoch else { return }
            self.syncStatus = "已同步 " + Date().formatted(date: .omitted, time: .shortened)
            if added > 0 && self.panel.isVisible && self.anchor == nil { self.reload(reset: false) }
          }
        } catch {
          self.failure(error)
          DispatchQueue.main.async { if self.cloud { self.syncStatus = "待重试" } }
        }
      }
    }
    syncTask = task
    DispatchQueue.main.asyncAfter(deadline: .now() + (now ? 0 : 1.5), execute: task)
  }
}
