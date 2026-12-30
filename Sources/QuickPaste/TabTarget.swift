import SwiftUI

// The transparent button owns the whole padded label, including its gaps.
// Active-always tracking also works in a nonactivating panel.
final class TabButton: NSButton {
  var click: (() -> Void)?
  var hover: ((Bool) -> Void)?
  private(set) var hovered = false
  private func setHover(_ value: Bool) {
    guard hovered != value else { return }
    hovered = value
    hover?(value)
  }
  weak var model: Controller?
  var isPrivateTab = false
  var customTag: CustomTag?
  private var tracking: NSTrackingArea?
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func menu(for event: NSEvent) -> NSMenu? {
    guard let customTag else { return super.menu(for: event) }
    return model?.tagMenu(for: customTag)
  }

  init() {
    super.init(frame: .zero)
    isBordered = false
    isTransparent = true
    title = ""
    focusRingType = .none
    target = self
    action = #selector(choose)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
  }
  @objc private func choose() {
    model?.hidePrivateTip()
    click?()
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    guard tracking == nil else { return }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    tracking = area
    addTrackingArea(area)
  }
  override func mouseEntered(with event: NSEvent) {
    setHover(true)
    if isPrivateTab { model?.showPrivateTip(transient: false) }
  }
  override func mouseExited(with event: NSEvent) {
    setHover(false)
    if isPrivateTab { model?.hidePrivateTip() }
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil && isPrivateTab && model?.privateTabButton === self {
      model?.hidePrivateTip()
    }
  }
}

struct TabSurface: View {
  let model: Controller
  let title: String
  let active: Bool
  let isPrivate: Bool
  let customTag: CustomTag?
  let action: () -> Void
  final class Hover: ObservableObject { @Published var active = false }
  @StateObject private var hover = Hover()
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let dark = scheme == .dark
    shape.fill(Color.indigo.opacity(active ? 0.07 : (dark ? 0.19 : 0.10)))
      .overlay(shape.strokeBorder(Color.indigo.opacity(active ? 0.38 : (dark ? 0.28 : 0.16))))
      .opacity(hover.active ? 1 : 0)
      .animation(reducedMotion ? nil : .easeOut(duration: 0.10), value: hover.active)
      .overlay {
        TabTarget(model: model, title: title, isPrivate: isPrivate, customTag: customTag, action: action) {
          hover.active = $0
        }
      }
  }
}

struct TabTarget: NSViewRepresentable {
  let model: Controller
  let title: String
  let isPrivate: Bool
  let customTag: CustomTag?
  let action: () -> Void
  let hover: (Bool) -> Void
  func makeNSView(context: Context) -> TabButton {
    let button = TabButton()
    button.model = model
    button.isPrivateTab = isPrivate
    if isPrivate { model.privateTabButton = button }
    return button
  }
  func updateNSView(_ button: TabButton, context: Context) {
    button.click = action
    button.hover = hover
    button.customTag = customTag
    button.setAccessibilityLabel(title)
    if isPrivate { button.setAccessibilityHelp(model.privateTabHelp) }
  }
}

extension Controller {
  func hidePrivateTip() {
    tipWork?.cancel()
    tipWork = nil
    if tipVisible { tipVisible = false }
  }
  func showPrivateTip(transient: Bool) {
    hidePrivateTip()
    guard privateTabHelp != nil, panel.isVisible, !settings, preview == nil, quickURL == nil else {
      return
    }
    tipVisible = true
    if transient {
      let work = DispatchWorkItem { [weak self] in self?.hidePrivateTip() }
      tipWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: work)
    }
  }
}

struct PrivateButtonAnchor: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}

struct PrivateTooltip: View {
  let text: String
  var body: some View {
    Text(text)
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(.white)
      .fixedSize()
      .padding(.horizontal, 12).padding(.vertical, 8)
      .background(Color(white: 0.13).opacity(0.97), in: RoundedRectangle(cornerRadius: 9))
      .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.18)))
      .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
      .frame(width: 240)
      .allowsHitTesting(false)
  }
}
