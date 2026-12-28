#if HYPASTE_RELEASE
  import Sparkle
  import SwiftUI

  // Only release builds share the publisher's identity. Never replace a locally
  // signed source build with a different identity via the update feed.
  @MainActor final class AppUpdates: NSObject, ObservableObject, NSMenuItemValidation {
    private let controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @Published private(set) var available = false
    private var observation: NSKeyValueObservation?

    override init() {
      super.init()
      observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
        [weak self] _, change in
        let enabled = change.newValue ?? false
        DispatchQueue.main.async { self?.available = enabled }
      }
    }

    var automatic: Bool {
      get { controller.updater.automaticallyChecksForUpdates }
      set {
        objectWillChange.send()
        controller.updater.automaticallyChecksForUpdates = newValue
      }
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { controller.updater.canCheckForUpdates }
    @objc func check() {
      guard controller.updater.canCheckForUpdates else { return }
      controller.checkForUpdates(nil)
    }
  }

  struct UpdateSettings: View {
    @ObservedObject var updates: AppUpdates
    var body: some View {
      HStack {
        Text(
          "轻贴 "
            + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
              ?? ""))
        Spacer()
        Toggle("每天自动检查更新", isOn: $updates.automatic)
        Button("检查更新…") { updates.check() }.disabled(!updates.available)
      }
    }
  }
#endif
