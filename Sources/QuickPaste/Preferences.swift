import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct Preferences: View {
  @ObservedObject var m: Controller
  @StateObject private var previewModeHelp = PreviewModeHelpHover()
  func setting<T>(_ name: String, _ fallback: T) -> Binding<T> {
    Binding(
      get: { m.prefs.object(forKey: name) as? T ?? fallback },
      set: { v in
        m.prefs.set(v, forKey: name)
        m.objectWillChange.send()
      })
  }
  private func historyLimit(
    _ title: String, _ key: String, unit: String, range: ClosedRange<Int>
  ) -> some View {
    LabeledContent(title) {
      HStack(spacing: 6) {
        TextField(
          title,
          value: Binding(
            get: { m.historyLimit(key, in: range) },
            set: { value in
              m.prefs.set(min(range.upperBound, max(range.lowerBound, value)), forKey: key)
              m.objectWillChange.send()
            }),
          format: .number.grouping(.never)
        )
        .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 100)
        Text(unit).frame(width: 28, alignment: .trailing)
      }
    }
  }
  private func editPrivateDuration() {
    let field = NSTextField(string: String(m.privateCustomMinutes))
    field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    guard m.ask("自定义解锁时长", "请输入分钟数，必须是正整数。", view: field) else { return }
    guard let minutes = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
      PrivateUnlockChoice.customRange.contains(minutes)
    else {
      m.hint = "请输入有效的正整数分钟数"
      return
    }
    m.hint = ""
    m.setPrivateUnlockChoice(.custom, customMinutes: minutes)
  }
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text("轻贴设置").font(.title2.bold())
        Spacer()
        Button("完成") { m.escape() }.buttonStyle(.borderedProminent)
      }.padding(.horizontal, 22).padding(.top, 20)
      Form {
        Section("快捷键") {
          ForEach(ShortcutAction.allCases, id: \.self) { action in
            ShortcutSetting(m: m, action: action)
          }
        }
        Section("常规") {
          LabeledContent("登录时启动") {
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
            ).labelsHidden().toggleStyle(.switch).disabled(m.test)
          }
          LabeledContent("自动粘贴") {
            HStack {
              if m.pasteAuthorized {
                Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("已授权")
              }
              Button("系统设置…") {
                NSWorkspace.shared.open(
                  URL(
                    string:
                      "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                )
              }
              .help("自动粘贴需要辅助功能权限。请在系统设置中授权轻贴。")
            }
          }
          DisclosureGroup("面板快捷键") {
            LabeledContent("选择记录", value: "卡片 ← → · 列表 ↑ ↓")
            LabeledContent("预览", value: "空格")
            LabeledContent("粘贴", value: "↵")
            LabeledContent("定位到复制位置", value: "⌘G")
          }
          Picker("卡片尺寸", selection: $m.cardSize) {
            ForEach(CardSize.allCases, id: \.self) { preset in
              Text("\(preset.title) · \(Int(preset.size.width)) × \(Int(preset.size.height))").tag(preset)
            }
          }.pickerStyle(.segmented)
        }
        Section("软件更新") {
          VersionSettings {
            #if HYPASTE_RELEASE
              if let updates = m.updates { CheckForUpdatesButton(updates: updates) }
            #else
              EmptyView()
            #endif
          }
          #if HYPASTE_RELEASE
            if let updates = m.updates { AutomaticUpdateSetting(updates: updates) }
          #endif
        }
        PreviewSettings(m: m, showsModeHelp: $previewModeHelp.active)
        Section("隐私与存储") {
          LabeledContent("私密分组解锁时长") {
            HStack {
              if m.privateUnlockChoice == .custom {
                Button("\(m.privateCustomMinutes) 分钟…", action: editPrivateDuration)
                  .accessibilityLabel("编辑自定义解锁时长 \(m.privateCustomMinutes) 分钟")
              }
              Picker(
                "私密分组解锁时长",
                selection: Binding(
                  get: { m.privateUnlockChoice },
                  set: { choice in
                    if choice == .custom { editPrivateDuration() } else { m.setPrivateUnlockChoice(choice) }
                  })
              ) {
                ForEach(PrivateUnlockChoice.allCases, id: \.self) { choice in
                  Text(choice.title).tag(choice)
                }
              }.labelsHidden()
            }
          }
          .help("从验证成功时起算。永久保持到手动上锁、睡眠、锁屏、切换用户或退出轻贴。")
          ExcludedApplications(m: m)
          LabeledContent("跳过疑似验证码") {
            Toggle(
              "跳过疑似验证码",
              isOn: Binding(
                get: { m.clip.skipCodes },
                set: { enabled in
                  m.prefs.set(enabled, forKey: "otp")
                  m.clip.skipCodes = enabled
                  m.objectWillChange.send()
                })
            ).labelsHidden().toggleStyle(.switch)
          }
          LabeledContent("记录其他设备复制的内容") {
            Toggle(
              "记录其他设备复制的内容",
              isOn: Binding(
                get: { m.clip.recordsRemote }, set: m.setRecordsRemoteClipboard)
            ).labelsHidden().toggleStyle(.switch)
          }
          .help("仅影响可识别的 Apple 通用剪贴板内容，独立于轻贴的 iCloud 同步。")
          LabeledContent("暂停记录") {
            HStack {
              if let until = m.suspended {
                Text("已暂停 · \(until.formatted(date: .omitted, time: .shortened)) 恢复")
                Button("恢复记录") { m.pause(0) }
              } else {
                Text("正在记录")
                Button("暂停 5 分钟") { m.pause(5) }
                Button("暂停 30 分钟") { m.pause(30) }
              }
            }
          }
          historyLimit("历史保留天数", "days", unit: "天", range: Controller.retentionDaysRange)
          historyLimit("普通历史存储上限", "mb", unit: "MB", range: Controller.storageMBRange)
          LabeledContent("导入与导出") {
            HStack {
              Button("导入…") { m.transfer(importing: true) }
              Button("导出选中…") { m.transfer(importing: false) }
              Button("导出普通历史…") { m.transfer(importing: false, all: true) }
            }
          }
          LabeledContent("清空普通历史") {
            Button("清空…", role: .destructive) { m.clearHistory() }
              .accessibilityLabel("清空普通历史…")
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
      }.formStyle(.grouped).defaultScrollAnchor(m.opensSyncSettings ? .bottom : .top)
      Text(m.hint).lineLimit(2).foregroundStyle(.indigo).padding(.bottom, 12)
    }
    .overlayPreferenceValue(PreviewModeHelpAnchor.self) { help in
      if previewModeHelp.active, let help {
        GeometryReader { geometry in
          let icon = geometry[help.bounds]
          let margin: CGFloat = 12
          let width = min(300, geometry.size.width - 2 * margin)
          let x = min(geometry.size.width - width - margin, max(margin, icon.maxX - width))
          let above = icon.midY > geometry.size.height / 2
          let shape = RoundedRectangle(cornerRadius: 8)
          Text(help.text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(width: width, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.14)))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
            .frame(maxHeight: .infinity, alignment: above ? .bottomLeading : .topLeading)
            .padding(.top, above ? 0 : icon.maxY + 6)
            .padding(.bottom, above ? geometry.size.height - icon.minY + 6 : 0)
            .offset(x: x)
        }.allowsHitTesting(false).accessibilityHidden(true)
      }
    }
  }
}

private final class PreviewModeHelpHover: ObservableObject {
  @Published var active = false
}

private struct PreviewModeHelpAnchor: PreferenceKey {
  struct Help {
    let bounds: Anchor<CGRect>
    let text: String
  }

  static let defaultValue: Help? = nil
  static func reduce(value: inout Help?, nextValue: () -> Help?) {
    value = nextValue() ?? value
  }
}

private struct PreviewModeHelpTracking: NSViewRepresentable {
  @Binding var hovered: Bool

  func makeNSView(context: Context) -> PreviewModeHelpTarget { PreviewModeHelpTarget() }
  func updateNSView(_ view: PreviewModeHelpTarget, context: Context) {
    view.hover = { hovered = $0 }
  }
}

final class PreviewModeHelpTarget: NSView {
  var hover: ((Bool) -> Void)?
  private(set) var hovered = false
  private weak var clip: NSClipView?

  init() {
    super.init(frame: .zero)
    clipsToBounds = true
    addTrackingArea(NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil))
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    if let clip { center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip) }
    clip = nil
    guard window != nil, let clip = enclosingScrollView?.contentView else {
      hovered = false
      return
    }
    self.clip = clip
    clip.postsBoundsChangedNotifications = true
    center.addObserver(
      self, selector: #selector(scrollChanged), name: NSView.boundsDidChangeNotification, object: clip)
  }

  private func setHover(_ value: Bool) {
    guard hovered != value else { return }
    hovered = value
    hover?(value)
  }

  @objc private func scrollChanged() {
    guard hovered, let window else { return }
    if !visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
      setHover(false)
    }
  }
  override func mouseEntered(with event: NSEvent) { setHover(!visibleRect.isEmpty) }
  override func mouseExited(with event: NSEvent) { setHover(false) }
}

struct ExcludedApplications: View {
  @ObservedObject var m: Controller
  @StateObject private var state = Selection()

  private final class Selection: ObservableObject {
    @Published var id: String?
    @Published var applications: [String: ApplicationDetails] = [:]
  }

  private struct ApplicationDetails {
    let name: String
    let icon: NSImage

    init(_ url: URL) {
      let bundle = Bundle(url: url)
      name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        ?? url.deletingPathExtension().lastPathComponent
      icon = NSWorkspace.shared.icon(forFile: url.path)
    }
  }
  private var ids: [String] { m.clip.excluded.sorted() }

  private func addApplications() {
    let panel = NSOpenPanel()
    panel.directoryURL = fm.urls(for: .applicationDirectory, in: .localDomainMask).first
    panel.allowedContentTypes = [.applicationBundle]
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.treatsFilePackagesAsDirectories = false
    panel.allowsMultipleSelection = true
    panel.prompt = "添加"
    panel.message = "选择要排除的应用"
    guard m.modal({ panel.runModal() }) == .OK else { return }
    var added = Set<String>()
    for url in panel.urls {
      guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else { continue }
      state.applications[id] = ApplicationDetails(url)
      added.insert(id)
    }
    guard !added.isEmpty else {
      m.hint = "所选应用无法识别"
      return
    }
    m.setExcluded(m.clip.excluded.union(added))
    state.id = added.sorted().first
  }

  var body: some View {
    LabeledContent("排除应用") {
      HStack(spacing: 6) {
        if ids.isEmpty { Text("无").foregroundStyle(.secondary) }
        Button(action: addApplications) {
          Image(systemName: "plus")
        }.accessibilityLabel("添加排除应用").help("添加排除应用")
        Button {
          guard let selection = state.id else { return }
          m.setExcluded(m.clip.excluded.subtracting([selection]))
          state.id = nil
        } label: {
          Image(systemName: "minus")
        }.accessibilityLabel("移除选中的应用").help("移除选中的应用").disabled(state.id == nil)
      }
    }
    if !ids.isEmpty {
      List(ids, id: \.self, selection: $state.id) { id in
        HStack(spacing: 8) {
          if let app = state.applications[id] {
            Image(nsImage: app.icon).resizable().aspectRatio(contentMode: .fit)
              .frame(width: 20, height: 20).accessibilityHidden(true)
            Text(app.name).help(id)
          } else {
            Image(systemName: "app.dashed").frame(width: 20, height: 20).accessibilityHidden(true)
            Text(id).help("未找到此应用")
          }
        }.tag(id)
      }
      .listStyle(.plain)
      .scrollContentBackground(.hidden)
      .frame(height: min(120, CGFloat(ids.count) * 28 + 8))
      .accessibilityLabel("已排除的应用")
      .onChange(of: ids, initial: true) { _, ids in
        var applications = state.applications.filter { m.clip.excluded.contains($0.key) }
        for id in ids where applications[id] == nil {
          if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            applications[id] = ApplicationDetails(url)
          }
        }
        state.applications = applications
      }
    }
  }
}

struct PreviewSettings: View {
  @ObservedObject var m: Controller
  @Binding var showsModeHelp: Bool
  final class Editor: ObservableObject {
    @Published var input = ""
    @Published var expanded = false
  }
  @StateObject private var editor = Editor()
  private var policy: PreviewPolicy { m.previewPolicy }
  var modeHelp: String {
    let warning = "将向网站发送完整路径和查询参数，可能包含密码、令牌或一次性验证码。"
    if policy.parseAll { return warning }
    if policy.keywords.isEmpty { return "敏感参数列表为空，所有链接都将解析。" + warning }
    return "只检查问号后的参数名，完整匹配且不区分大小写。命中任意一项时只预览站点首页。"
  }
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
      LabeledContent("预览方式") {
        HStack(spacing: 8) {
          Picker(
            "预览方式",
            selection: Binding(get: { policy.parseAll }, set: { m.previewPolicy.parseAll = $0 })
          ) {
            Text("按参数过滤").tag(false)
            Text("所有链接都解析").tag(true)
          }.labelsHidden().pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
          Image(systemName: "info.circle")
            .foregroundStyle(policy.parseAll || policy.keywords.isEmpty ? Color.orange : .secondary)
            .accessibilityLabel(modeHelp)
            .overlay {
              PreviewModeHelpTracking(hovered: $showsModeHelp).padding(-4)
            }
            .anchorPreference(key: PreviewModeHelpAnchor.self, value: .bounds) {
              .init(bounds: $0, text: modeHelp)
            }
            .onDisappear { showsModeHelp = false }
        }
      }
      if !policy.parseAll {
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
