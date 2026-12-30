import SwiftUI

struct ShortcutSetting: View {
  @ObservedObject var m: Controller
  let action: ShortcutAction

  var body: some View {
    let recording = m.shortcutRecording.flatMap { $0.action == action ? $0 : nil }
    VStack(alignment: .trailing, spacing: 5) {
      HStack(alignment: .center) {
        if action == .copyWithoutHistory {
          Text(action.title).help("在当前应用复制，跳过轻贴历史。需要辅助功能权限。")
        } else {
          Text(action.title)
        }
        Spacer(minLength: 12)
        ShortcutRecorder(m: m, action: action, value: m.shortcut(action), recording: recording)
          .frame(width: 120, height: 26)
      }
      if let problem = recording?.problem {
        Text(problem).font(.caption).foregroundStyle(Color.red)
      } else if m.shortcutFailures.contains(action) {
        Text("这个快捷键不可用，请重新录制。").font(.caption).foregroundStyle(Color.red)
      }
    }
  }
}

private struct ShortcutRecorder: NSViewRepresentable {
  let m: Controller
  let action: ShortcutAction
  let value: Shortcut?
  let recording: ShortcutRecording?

  func makeNSView(context: Context) -> ShortcutRecorderControl {
    ShortcutRecorderControl(m: m, action: action)
  }

  func updateNSView(_ view: ShortcutRecorderControl, context: Context) {
    view.update(value: value, recording: recording)
  }
}

final class ShortcutRecorderControl: NSView {
  private final class RecordButton: NSButton {
    var lostFocus: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
      guard super.resignFirstResponder() else { return false }
      lostFocus?()
      return true
    }
  }

  weak var model: Controller?
  let action: ShortcutAction
  private let recordButton = RecordButton()
  private let clearButton = NSButton()
  private var recording = false

  init(m: Controller, action: ShortcutAction) {
    model = m
    self.action = action
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 6
    recordButton.target = self
    recordButton.action = #selector(toggleRecording)
    recordButton.isBordered = false
    recordButton.setButtonType(.momentaryChange)
    recordButton.lostFocus = { [weak self] in
      guard let self, self.model?.shortcutRecording?.action == self.action else { return }
      self.model?.cancelShortcutRecording()
    }
    let clearTitle = "清除\(action.title)快捷键"
    clearButton.target = self
    clearButton.action = #selector(clearShortcut)
    clearButton.isBordered = false
    clearButton.setButtonType(.momentaryChange)
    clearButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: clearTitle)?
      .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
    clearButton.contentTintColor = .secondaryLabelColor
    clearButton.toolTip = clearTitle
    clearButton.setAccessibilityLabel(clearTitle)
    addSubview(recordButton)
    addSubview(clearButton)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    recordButton.frame = bounds
    clearButton.frame = NSRect(x: bounds.maxX - 21, y: bounds.midY - 10, width: 20, height: 20)
  }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor =
      (recording ? NSColor.controlAccentColor : .labelColor).withAlphaComponent(recording ? 0.12 : 0.10).cgColor
    layer?.borderWidth = recording ? 1 : 0
    layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
  }

  func containsPoint(inWindow point: NSPoint) -> Bool {
    bounds.contains(convert(point, from: nil))
  }

  func update(value: Shortcut?, recording: ShortcutRecording?) {
    self.recording = recording != nil
    let title: String
    if let recording {
      let modifiers = Shortcut.symbols(recording.modifiers)
      title = modifiers.isEmpty ? "请按快捷键" : modifiers + " …"
    } else {
      title = value?.display ?? "未设置"
    }
    recordButton.attributedTitle = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: value == nil || recording != nil ? 11 : 13, weight: .medium),
      .foregroundColor: value == nil && recording == nil ? NSColor.secondaryLabelColor : .labelColor,
    ])
    recordButton.setAccessibilityLabel("\(action.title)快捷键，\(title)")
    recordButton.toolTip = recording == nil ? "录制\(action.title)快捷键" : "按 Esc 取消录制"
    clearButton.isHidden = value == nil || recording != nil
    needsDisplay = true
  }

  @objc private func toggleRecording() {
    guard let m = model, let panel = window as? Panel else { return }
    if m.shortcutRecording?.action == action {
      m.cancelShortcutRecording()
    } else if panel.makeFirstResponder(recordButton) {
      panel.shortcutRecorder = self
      m.beginShortcutRecording(action, modifiers: NSEvent.modifierFlags)
    }
  }

  @objc private func clearShortcut() { model?.clearShortcut(action) }
}
