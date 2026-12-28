import SwiftUI

private struct TransparencyGrid: View {
  // Repeat one 16 pt tile at native scale regardless of the image's aspect ratio.
  private static let tile = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
    NSColor.white.setFill()
    rect.fill()
    NSColor(srgbRed: 0.94, green: 0.94, blue: 0.94, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 8, height: 8).fill()
    NSRect(x: 8, y: 8, width: 8, height: 8).fill()
    return true
  }
  var body: some View {
    Image(nsImage: Self.tile).resizable(resizingMode: .tile)
      .interpolation(.none).accessibilityHidden(true).allowsHitTesting(false)
  }
}

struct Thumbnail: View {
  let m: Controller, e: Entry
  var expanded = false
  final class Loader: ObservableObject { @Published var asset: ThumbnailAsset? }
  @StateObject var loader = Loader()
  var body: some View {
    let bitmap = e.kind == .image || loader.asset?.dimensions != nil
    ZStack {
      if bitmap { TransparencyGrid() }
      if let asset = loader.asset {
        Image(nsImage: asset.image).resizable().scaledToFit().padding(bitmap ? 0 : 8)
      } else {
        Image(systemName: e.kind == .image ? "photo" : "doc.fill").font(.system(size: 48))
          .foregroundStyle(.indigo)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .overlay(alignment: .bottom) {
      if let size = loader.asset?.dimensions {
        Text(size).font(.system(size: 12, weight: .medium).monospacedDigit())
          .lineLimit(1).foregroundStyle(Color(white: 0.32))
          .padding(.horizontal, 9).padding(.vertical, 3)
          .background(Color(white: 0.91).opacity(0.94), in: Capsule())
          .padding(.bottom, 8).allowsHitTesting(false)
      }
    }
    .onAppear { m.thumb(e, expanded: expanded) { loader.asset = $0 } }
  }
}
struct ClipCell: View {
  let m: Controller, e: Entry, index: Int, row: Bool, selected: Bool, located: Bool
  var visible = true
  @Environment(\.colorScheme) var scheme
  func same(_ other: Self) -> Bool {
    e == other.e && selected == other.selected && row == other.row && located == other.located
      && visible == other.visible
  }
  var body: some View {
    VStack(spacing: 0) {
      if !row {
        face.clipped().overlay(alignment: .bottomTrailing) {
          if located {
            Text("复制位置").font(.caption.bold()).padding(6).background(
              .regularMaterial, in: Capsule()
            ).padding(8)
          }
        }
      }
      source.frame(height: row ? 63 : 54)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        row && selected ? Color.indigo.opacity(0.14) : Color(nsColor: .controlBackgroundColor)
      )
      .clipShape(RoundedRectangle(cornerRadius: row ? 12 : 17))
      .overlay(
        RoundedRectangle(cornerRadius: row ? 13 : 19).inset(by: row ? 1 : -2.5).stroke(
          selected || located ? Color.indigo : Color.primary.opacity(0.045),
          lineWidth: selected || located ? 2 : 1)
      )
      .shadow(color: .black.opacity(row ? 0 : 0.07), radius: 4, y: 2)
      .contentShape(Rectangle())
      .help(
        [
          e.title, e.note, e.machine, e.time.formatted(date: .complete, time: .standard),
          e.tags.joined(separator: " · "),
        ].filter { !$0.isEmpty }.joined(separator: "\n")
      )
      .onTapGesture(count: 2) { m.doubleClick(e) }
      .contextMenu { actions }
      .onDrag { m.dragProvider(e) }
      .dropDestination(for: String.self) { _, _ in m.drop(before: e) }
      .environment(\.locale, Locale(identifier: "zh_CN"))
  }
  var source: some View {
    HStack(spacing: 8) {
      if !e.bundle.isEmpty,
        let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: e.bundle)
      {
        Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(
          width: 26, height: 26)
      } else {
        Image(systemName: "doc.on.clipboard.fill").font(.title3).foregroundStyle(.indigo).frame(
          width: 26)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(
          row
            ? (e.title.isEmpty || e.preview.isEmpty ? e.caption : e.caption + " · " + e.output)
            : e.source
        ).font(.system(size: row ? 14 : 12, weight: .semibold)).lineLimit(1)
        HStack(spacing: 4) {
          if row { Text(e.source) }
          Text(relative)
        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if e.star { Image(systemName: "star.fill").foregroundStyle(.orange).font(.caption) }
      if index >= 0 && index < 9 {
        Text("⌘\(index+1)").font(.caption).foregroundStyle(.secondary).padding(4).background(
          .primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
      }
      Menu {
        actions
      } label: {
        Image(systemName: "ellipsis")
      }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().frame(width: 18)
    }.padding(.horizontal, 12)
  }
  var relative: String {
    let sec = max(0, Int(-e.time.timeIntervalSinceNow))
    if sec < 60 { return "刚刚" }
    if sec < 3600 { return "\(sec/60) 分钟前" }
    if sec < 86400 { return "\(sec/3600) 小时前" }
    return e.time.formatted(date: .numeric, time: .omitted)
  }
  @ViewBuilder var face: some View {
    if e.kind == .color, let c = Swatch(e.preview) {
      ZStack {
        Color.white.overlay(Color(red: c.r, green: c.g, blue: c.b, opacity: c.a))
        VStack(spacing: 12) {
          Text(e.output).font(
            .system(size: e.output.count > 12 ? 16 : 25, weight: .semibold, design: .monospaced)
          ).multilineTextAlignment(.center).padding(.horizontal, 8)
          Text(e.title.isEmpty ? c.output("HEX") : e.title).font(.caption).opacity(0.82)
        }.foregroundStyle(c.dark ? .white : .black)
      }.overlay(alignment: .topTrailing) {
        Menu {
          formats
        } label: {
          Text(e.format)
        }.menuStyle(.borderlessButton).fixedSize().padding(6).background(
          .thinMaterial, in: RoundedRectangle(cornerRadius: 7)
        ).padding(10)
      }
    } else if e.kind == .image || e.kind == .files {
      VStack(spacing: 6) {
        Thumbnail(m: m, e: e).id(e.hash)
        if e.kind == .files || !e.title.isEmpty {
          Text(e.caption).lineLimit(2).fontWeight(.medium).padding(.horizontal, 12).padding(
            .bottom, 14)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.indigo.opacity(0.07))
    } else if e.kind == .link {
      LinkFace(model: m, links: m.links, entry: e, visible: visible).id(e.id)
    } else {
      let code = e.kind == .code
      VStack(alignment: .leading, spacing: 10) {
        if !e.title.isEmpty {
          Text(e.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
        }
        Text(e.preview).font(.system(size: code ? 13 : 15, design: code ? .monospaced : .default))
          .lineSpacing(6).multilineTextAlignment(.leading).frame(
            maxWidth: .infinity, alignment: .leading)
        if !e.tags.isEmpty {
          Spacer(minLength: 0)
          Text(e.tags.joined(separator: "  ·  ")).font(.caption).lineLimit(1).opacity(0.7)
        }
      }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(code ? Color(red: 0.8, green: 0.87, blue: 1) : .primary)
        .background(
          code
            ? Color(red: 0.13, green: 0.15, blue: 0.22)
            : Color.orange.opacity(scheme == .dark ? 0.13 : 0.08))
    }
  }
  @ViewBuilder var formats: some View {
    ForEach(Swatch.modes, id: \.self) { mode in
      Button((e.format == mode ? "✓ " : "") + mode) {
        m.update(e) { $0.format = mode }
        m.hint = mode == "原始" ? "" : "保留原值，转换结果可能舍入，透明色使用带透明度编码"
      }
    }
  }
  @ViewBuilder var actions: some View {
    Button("定位到复制位置") { m.locate(e) }
    Button(e.kind == .files ? "粘贴文件" : "粘贴") { m.paste([e]) }
    if e.kind == .color { Menu("颜色编码") { formats } }
    if e.kind == .files {
      Menu("粘贴为") {
        ForEach(["完整路径", "文件名", "无扩展名", "Markdown", "图片"], id: \.self) { mode in
          Button(mode) { m.paste([e], mode: mode) }
        }
      }
      Button("快速查看") { m.showPreview(e, systemQuickLook: true) }
      Button("打开") { m.files(e, "open") }
      Button("在 Finder 中显示") { m.files(e, "show") }
      Button("显示简介") { m.files(e, "info") }
      if !e.saved {
        Button("重新关联…") { m.relink(e) }
        Button("保存独立副本") { m.files(e, "copy") }
      }
      Button("同步此文件…") { m.files(e, "sync") }
    } else if e.kind == .image {
      Button("向右旋转并新建") { m.transform(e, "rotate") }
      Button("压缩并新建") { m.transform(e, "compress") }
      Button("另存为 PNG…") { m.transform(e, "save") }
    } else {
      Button("粘贴纯文本") { m.paste([e], mode: "纯文本") }
      Button("编辑为新记录…") { m.newText(e) }
      Button("编辑后粘贴…") { m.newText(e, paste: true) }
      if e.kind == .link, PreviewTarget(e.preview, policy: m.previewPolicy) != nil {
        Button("刷新网页预览") { m.loadLink(e) }
      }
    }
    Divider()
    Button("隔空投送…" + ([Kind.files, .image, .link].contains(e.kind) ? "" : "（以 .txt 发送）")) {
      m.share(e, air: true)
    }
    Button("LocalSend…") { m.share(e, air: false) }
    Divider()
    Button(e.star ? "取消收藏" : "收藏") { m.update(e) { $0.star.toggle() } }
    Button("标题、备注与标签…") { m.annotate(e) }
    Menu("标签") {
      ForEach(m.tags, id: \.self) { tag in
        Button((e.tags.contains(tag) ? "✓ " : "") + tag) {
          m.update(e) { x in
            if x.tags.contains(tag) { x.tags.removeAll { $0 == tag } } else { x.tags.append(tag) }
          }
        }
      }
      Button("添加标签…") { m.annotate(e) }
    }
    if !e.shared && !e.locked { Button("移入私密分组") { m.lock(e) } }
    Button("加入顺序队列") { m.enqueue(m.selected.contains(e.id) ? m.chosen : [e]) }
    if !e.bundle.isEmpty { Button("以后排除「\(e.source)」") { m.exclude(e.bundle) } }
    Divider()
    Button("移除记录", role: .destructive) { m.delete([e]) }
  }
}

struct LinkFace: View {
  let model: Controller
  @ObservedObject var links: LinkPreviews
  let entry: Entry
  var visible = true
  var fullText: String?
  final class Content: ObservableObject {
    @Published var art: LinkArtwork?
    var icon: NSImage?
    var cover: NSImage?
    func apply(_ value: LinkArtwork?) {
      icon = value?.icon.flatMap { NSImage(data: $0) }
      cover = value?.cover.flatMap { NSImage(data: $0) }
      art = value
    }
  }
  @StateObject private var content = Content()
  private var text: String { fullText ?? entry.preview }
  private var host: String { URL(string: text)?.host ?? "链接" }
  private var target: PreviewTarget? { PreviewTarget(text, policy: model.previewPolicy) }
  private var siteOnly: Bool { content.art?.siteOnly ?? target?.siteOnly ?? false }
  private var title: String {
    if !entry.title.isEmpty { return entry.title }
    if let name = content.art?.title, !name.isEmpty { return name }
    return host
  }
  private var loading: Bool { links.states[entry.id] == .loading }
  private var label: String {
    if loading { return "取消" }
    if links.states[entry.id] == .failed { return "重试" }
    if content.art != nil { return "刷新" }
    return siteOnly ? "预览首页" : "加载预览"
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ZStack {
        LinearGradient(
          colors: [Color.indigo.opacity(0.22), Color.blue.opacity(0.06)], startPoint: .topLeading,
          endPoint: .bottomTrailing)
        if let cover = content.cover {
          GeometryReader { proxy in
            Image(nsImage: cover).resizable().scaledToFill()
              .frame(width: proxy.size.width, height: proxy.size.height).clipped()
          }
        } else if let icon = content.icon {
          Image(nsImage: icon).resizable().scaledToFit().frame(width: 44, height: 44)
        } else {
          Image(systemName: siteOnly ? "lock.shield" : "globe").font(
            .system(size: 36, weight: .medium)
          ).foregroundStyle(.indigo)
        }
      }.frame(minHeight: 54, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
          if target != nil {
            Button {
              if loading { links.cancel(entry.id, model: model) } else { model.loadLink(entry) }
            } label: {
              HStack(spacing: 4) {
                if loading {
                  ProgressView().controlSize(.mini)
                } else {
                  Image(systemName: content.art == nil ? "eye" : "arrow.clockwise")
                }
                Text(label)
              }.font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 5).background(
                  .regularMaterial, in: Capsule())
            }.buttonStyle(.plain).padding(9)
          }
        }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          if let icon = content.icon {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: 16, height: 16)
          }
          Text(title).font(.system(size: fullText == nil ? 14 : 18, weight: .semibold)).lineLimit(2)
            .truncationMode(.middle)
        }
        if links.states[entry.id] == .failed {
          Text("暂无公开预览，仍可粘贴").font(.caption).foregroundStyle(.secondary)
        } else if let details = content.art?.videoDetails {
          Text(details).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(
            .secondary)
        } else if content.art?.siteOnly == true {
          Text("站点首页 · " + host).font(.caption).lineLimit(1).foregroundStyle(.secondary)
        }
        if fullText != nil {
          ScrollView {
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          }
          .font(.body).foregroundStyle(.secondary).frame(maxHeight: 54)
        } else if content.art?.videoDetails == nil {
          Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
        }
      }.padding(.horizontal, 14).padding(.vertical, 12)
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .background(Color(nsColor: .controlBackgroundColor))
      .task(id: visible ? links.states[entry.id] : .cancelled) {
        guard visible, !loading else { return }
        let policy = model.previewPolicy
        let artwork: LinkArtwork? = await withCheckedContinuation { continuation in
          model.perform {
            continuation.resume(returning: try? model.db.cachedPreview(entry, policy: policy))
          }
        }
        guard !Task.isCancelled else { return }
        content.apply(artwork)
        if artwork == nil { model.loadLink(entry, automatic: true) }
      }
  }
}
