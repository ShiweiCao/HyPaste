import SwiftUI

private func highlightedText(_ text: String, query: String) -> Text {
  guard let first = SearchMatch.range(in: text, query: query) else { return Text(text) }
  var output = AttributedString()
  var cursor = text.startIndex
  var match: Range<String.Index>? = first
  while let found = match {
    output += AttributedString(text[cursor..<found.lowerBound])
    var highlighted = AttributedString(text[found])
    highlighted.backgroundColor = Color(red: 0.99, green: 0.84, blue: 0.45)
    highlighted.foregroundColor = Color(red: 0.23, green: 0.13, blue: 0.04)
    output += highlighted
    cursor = found.upperBound
    match = SearchMatch.range(in: text, query: query, within: cursor..<text.endIndex)
  }
  output += AttributedString(text[cursor...])
  return Text(output)
}

// Let AppKit consume source-icon clicks before the card's double-click gesture.
final class SourceFilterButton: NSButton {
  var filter: (() -> Void)?
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  @objc func applyFilter() { filter?() }
}

private struct SourceFilterTarget: NSViewRepresentable {
  let source: String
  let action: () -> Void

  func makeNSView(context: Context) -> SourceFilterButton {
    let button = SourceFilterButton(frame: .zero)
    button.isBordered = false
    button.isTransparent = true
    button.focusRingType = .none
    button.target = button
    button.action = #selector(SourceFilterButton.applyFilter)
    return button
  }
  func updateNSView(_ button: SourceFilterButton, context: Context) {
    button.filter = action
    button.toolTip = "按来源筛选：\(source)"
    button.setAccessibilityLabel("按来源筛选：\(source)")
  }
}

final class AppSourceStyle {
  private static let cache: NSCache<NSString, AppSourceStyle> = {
    let cache = NSCache<NSString, AppSourceStyle>()
    cache.countLimit = 64
    return cache
  }()
  let icon: NSImage?
  lazy var accent = icon.flatMap(Self.dominantColor)

  private init(icon: NSImage?) { self.icon = icon }

  static func forBundle(_ bundle: String) -> AppSourceStyle? {
    guard !bundle.isEmpty else { return nil }
    let key = bundle as NSString
    if let cached = cache.object(forKey: key) { return cached }
    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
      .map { NSWorkspace.shared.icon(forFile: $0.path) }
    let style = AppSourceStyle(icon: icon)
    cache.setObject(style, forKey: key)
    return style
  }

  static func dominantColor(_ icon: NSImage) -> NSColor? {
    let side = 12
    guard let canvas = CGContext(
      data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
      let bytes = canvas.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
    icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()

    var bins: [Int: (weight: Int, r: Int, g: Int, b: Int)] = [:]
    for offset in stride(from: 0, to: side * side * 4, by: 4) {
      let alpha = Int(bytes[offset + 3])
      guard alpha > 180 else { continue }
      let r = Int(bytes[offset]) * 255 / alpha
      let g = Int(bytes[offset + 1]) * 255 / alpha
      let b = Int(bytes[offset + 2]) * 255 / alpha
      let bin = (r / 32) * 64 + (g / 32) * 8 + b / 32
      // Prefer the icon's accent when its background is predominantly neutral.
      let weight = max(r, g, b) - min(r, g, b) > 45 ? 5 : 1
      let previous = bins[bin, default: (0, 0, 0, 0)]
      bins[bin] = (previous.weight + weight, previous.r + r * weight,
        previous.g + g * weight, previous.b + b * weight)
    }
    guard let color = bins.max(by: { ($0.value.weight, $0.key) < ($1.value.weight, $1.key) })?.value
    else { return nil }
    let scale = CGFloat(color.weight * 255)
    return NSColor(srgbRed: CGFloat(color.r) / scale, green: CGFloat(color.g) / scale,
      blue: CGFloat(color.b) / scale, alpha: 1)
  }
}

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
    .onHover { [loader] entered in
      guard !expanded else { return }
      let owner = ObjectIdentifier(loader)
      if !entered {
        m.panel.dismissImageHover(owner: owner)
      } else if e.kind == .image || loader.asset?.dimensions != nil {
        m.panel.beginImageHover(e, owner: owner) { [weak loader = loader] in loader?.asset?.image }
      }
    }
    .onDisappear { m.panel.dismissImageHover(owner: ObjectIdentifier(loader)) }
  }
}
struct ClipCell: View {
  let m: Controller, e: Entry, index: Int, row: Bool, selected: Bool, located: Bool
  var visible = true
  var compact = false
  var selectionOrder: Int?
  var searchQuery = ""
  var searchExcerpt: String?
  var shortcutEmphasized = false
  @Environment(\.colorScheme) var scheme
  final class DetailsLoader: ObservableObject {
    @Published var loaded: (hash: String, value: EntryDetails)?
  }
  @StateObject private var detailsLoader = DetailsLoader()
  func same(_ other: Self) -> Bool {
    e == other.e && selected == other.selected && row == other.row && located == other.located
      && visible == other.visible && compact == other.compact && selectionOrder == other.selectionOrder
      && searchQuery == other.searchQuery && searchExcerpt == other.searchExcerpt
      && shortcutEmphasized == other.shortcutEmphasized
  }
  var body: some View {
    let appStyle = e.sourceBundle.flatMap(AppSourceStyle.forBundle)
    let needsLegacy = !row && e.details == nil && EntryDetails.supports(e.kind)
    let completePreview = needsLegacy && e.kind != .files && e.preview.count < Entry.previewLimit
    let legacyKey = needsLegacy && !completePreview && visible ? e.hash : nil
    let loaded = needsLegacy ? detailsLoader.loaded : nil
    let details = e.details
      ?? (completePreview ? EntryDetails.text(e.preview, kind: e.kind) : nil)
      ?? (loaded?.hash == e.hash ? loaded?.value : nil)
    VStack(spacing: 0) {
      if !row {
        face(details).clipped().overlay(alignment: .bottomTrailing) {
          if located && details == nil { locationBadge.padding(8) }
        }
      }
      source(appStyle?.icon).frame(height: row ? 63 : 54)
        .background(row ? Color.clear : appStyle?.accent.map { Color(nsColor: $0).opacity(0.10) } ?? .clear)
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
      .task(id: legacyKey) {
        guard let legacyKey, detailsLoader.loaded?.hash != legacyKey,
          let value = await m.legacyDetails(e), !Task.isCancelled
        else { return }
        detailsLoader.loaded = (legacyKey, value)
      }
      .environment(\.locale, Locale(identifier: "zh_CN"))
  }
  var locationBadge: some View {
    Text("复制位置").font(.caption.bold()).padding(6).background(.regularMaterial, in: Capsule())
  }
  func source(_ icon: NSImage?) -> some View {
    let iconSize: CGFloat = compact ? 22 : 26
    let headline = row ? (searchExcerpt ?? rowHeadline) : e.displaySource
    return HStack(spacing: compact ? 5 : 8) {
      if let selectionOrder {
        Text("\(selectionOrder)").font(.caption2.weight(.semibold).monospacedDigit()).fixedSize()
          .foregroundStyle(.white).padding(.horizontal, 4).padding(.vertical, 2)
          .background(Color.indigo, in: Capsule()).accessibilityLabel("选中顺序 \(selectionOrder)")
      }
      sourceIcon(icon).frame(width: iconSize, height: iconSize)
        .accessibilityHidden(true)
        .overlay {
          if !e.displaySource.isEmpty {
            SourceFilterTarget(source: e.displaySource) { m.filterSource(e) }
          }
        }
      VStack(alignment: .leading, spacing: 2) {
        highlightedText(headline, query: searchQuery)
          .font(.system(size: row ? 14 : 12, weight: .semibold)).lineLimit(1)
        HStack(spacing: 4) {
          if row { highlightedText(e.displaySource, query: searchQuery) }
          Text(e.relativeTime())
        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      if e.star { Image(systemName: "star.fill").foregroundStyle(.orange).font(.caption) }
      if index >= 0 && index < 9 {
        Text("⌘\(index+1)").font(.caption).fixedSize()
          .foregroundStyle(shortcutEmphasized ? Color.white : .secondary.opacity(0.78))
          .padding(compact ? 3 : 4)
          .background(shortcutEmphasized ? Color.indigo : .clear, in: RoundedRectangle(cornerRadius: 5))
      }
      Menu {
        actions
      } label: {
        Image(systemName: "ellipsis")
      }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().frame(width: 18)
    }.padding(.horizontal, compact ? 9 : 12)
  }
  var rowHeadline: String {
    e.title.isEmpty || e.preview.isEmpty ? e.caption : e.caption + " · " + e.output
  }
  @ViewBuilder func sourceIcon(_ icon: NSImage?) -> some View {
    if e.isRemoteClipboard {
      Image(systemName: "laptopcomputer.and.iphone").font(.title3).foregroundStyle(.secondary)
    } else if let icon {
      Image(nsImage: icon).resizable()
    } else {
      Image(systemName: "doc.on.clipboard.fill").font(.title3).foregroundStyle(.indigo)
    }
  }
  @ViewBuilder func face(_ details: EntryDetails?) -> some View {
    if e.kind == .color, let c = Swatch(e.preview) {
      ZStack {
        Color.white.overlay(Color(red: c.r, green: c.g, blue: c.b, opacity: c.a))
        VStack(spacing: 12) {
          highlightedText(e.output, query: searchQuery).font(
            .system(size: e.output.count > 12 ? 16 : 25, weight: .semibold, design: .monospaced)
          ).multilineTextAlignment(.center).padding(.horizontal, 8)
          highlightedText(e.title.isEmpty ? c.output("HEX") : e.title, query: searchQuery)
            .font(.caption).opacity(0.82)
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
          if let files = details?.files {
            VStack(alignment: .leading, spacing: 4) {
              highlightedText(e.caption, query: searchQuery).lineLimit(2).fontWeight(.medium)
              Text(files.label).font(.caption).lineLimit(2).opacity(0.8)
              if let size = files.sizeLabel {
                detailLine(size)
              } else if located {
                locationBadge.frame(maxWidth: .infinity, alignment: .trailing)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 12).padding(.bottom, 14).layoutPriority(1)
          } else {
            highlightedText(e.caption, query: searchQuery).lineLimit(2).fontWeight(.medium)
              .padding(.horizontal, 12)
              .padding(.bottom, 14)
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.indigo.opacity(0.07))
    } else if e.kind == .link {
      LinkFace(model: m, links: m.links, entry: e, visible: visible, searchQuery: searchQuery).id(e.id)
    } else {
      let code = e.kind == .code
      let token = e.isShortToken
      VStack(alignment: .leading, spacing: 10) {
        if !e.title.isEmpty {
          highlightedText(e.title, query: searchQuery).font(.system(size: 17, weight: .semibold))
            .lineLimit(2)
        }
        if token {
          highlightedText(searchExcerpt ?? e.preview, query: searchQuery)
            .font(.system(size: compact ? 23 : 27, weight: .semibold, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          highlightedText(searchExcerpt ?? e.preview, query: searchQuery)
            .font(.system(size: code ? 13 : 15, design: code ? .monospaced : .default))
            .lineSpacing(6).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        if !e.tags.isEmpty || details != nil {
          if !token { Spacer(minLength: 0) }
          VStack(alignment: .leading, spacing: 4) {
            if !e.tags.isEmpty {
              highlightedText(e.tags.joined(separator: "  ·  "), query: searchQuery)
                .font(.caption).lineLimit(1).opacity(0.7)
            }
            if let label = details?.label { detailLine(label) }
          }.layoutPriority(1)
        }
      }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(code ? Color(red: 0.8, green: 0.87, blue: 1) : .primary)
        .background(
          code
            ? Color(red: 0.13, green: 0.15, blue: 0.22)
            : Color.orange.opacity(scheme == .dark ? 0.13 : 0.08))
    }
  }
  func detailLine(_ text: String) -> some View {
    HStack(spacing: 4) {
      Text(text).font(.caption).monospacedDigit().lineLimit(1).opacity(0.8)
      if located {
        Spacer(minLength: 0)
        locationBadge.fixedSize()
      }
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
    if let bundle = e.sourceBundle {
      Button("以后排除「\(e.displaySource)」") { m.exclude(bundle) }
    }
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
  var searchQuery = ""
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
          highlightedText(title, query: searchQuery)
            .font(.system(size: fullText == nil ? 14 : 18, weight: .semibold)).lineLimit(2)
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
          highlightedText(text, query: searchQuery).font(.caption).foregroundStyle(.secondary)
            .lineLimit(2).truncationMode(.middle)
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
