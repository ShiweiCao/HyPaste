import SwiftUI

struct VersionSettings<CheckButton: View>: View {
  @StateObject private var disclosure = Disclosure()
  private let changelog = Changelog.current
  @ViewBuilder var checkButton: () -> CheckButton

  private final class Disclosure: ObservableObject {
    @Published var expanded = false
  }

  var body: some View {
    HStack {
      Text(changelog.version.map { "轻贴 \($0)" } ?? "轻贴（开发构建）")
      Spacer()
      ChangelogButton(expanded: $disclosure.expanded).fixedSize()
      checkButton()
    }
    if disclosure.expanded {
      if changelog.entries.isEmpty {
        Text("此版本暂无更新日志。").foregroundStyle(.secondary)
      } else {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(changelog.entries.indices, id: \.self) { index in
            let entry = changelog.entries[index]
            Text("\(Text(entry.title).bold())　\(entry.detail)")
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
      }
    }
  }
}

private struct ChangelogButton: NSViewRepresentable {
  @Binding var expanded: Bool

  final class Coordinator: NSObject {
    var toggle: (() -> Void)?
    @objc func press() { toggle?() }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSButton {
    let button = NSButton(
      title: "更新日志", target: context.coordinator, action: #selector(Coordinator.press))
    button.imagePosition = .imageLeading
    button.setAccessibilityIdentifier("settings.changelog")
    return button
  }

  func updateNSView(_ button: NSButton, context: Context) {
    context.coordinator.toggle = { expanded.toggle() }
    button.image = NSImage(
      systemSymbolName: expanded ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
    button.setAccessibilityExpanded(expanded)
    button.setAccessibilityValue(expanded ? "已展开" : "已折叠")
  }
}

#if HYPASTE_RELEASE
  struct CheckForUpdatesButton: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
      Button("检查更新…") { updates.check() }.disabled(!updates.available)
    }
  }

  struct AutomaticUpdateSetting: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
      LabeledContent("每天自动检查更新") {
        Toggle("每天自动检查更新", isOn: $updates.automatic).labelsHidden().toggleStyle(.switch)
      }
    }
  }
#endif
