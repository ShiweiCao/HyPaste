import AppKit
import ApplicationServices
import Carbon

final class UnrecordedCopy {
  enum Observation { case waiting, copied, timedOut }

  private static let responseTimeout: TimeInterval = 1.2
  private static let quietPeriod: TimeInterval = 0.12
  private static let maximumSettleTime: TimeInterval = 0.30
  private let responseDeadline: TimeInterval
  private var count: Int
  private var settleDeadline: TimeInterval?
  private var quietDeadline: TimeInterval?

  init(count: Int, started: TimeInterval) {
    self.count = count
    responseDeadline = started + Self.responseTimeout
  }

  func observe(count: Int, own: Int?, at now: TimeInterval) -> Observation {
    // changeCount has no writer information. Group nearby writes without reading any formats.
    if count != self.count {
      self.count = count
      if count != own {
        if settleDeadline == nil {
          settleDeadline = min(now, responseDeadline) + Self.maximumSettleTime
        }
        quietDeadline = now + Self.quietPeriod
      }
    }
    if let settleDeadline, let quietDeadline {
      return now < min(settleDeadline, quietDeadline) ? .waiting : .copied
    }
    return now < responseDeadline ? .waiting : .timedOut
  }
}

enum UnrecordedCopyFailure: String, Error {
  case noTarget = "请在其他应用选中内容后再使用"
  case noPermission = "请在轻贴设置中开启辅助功能"
  case changedTarget = "前台应用或窗口已变化，请重试"
  case unavailable = "无法发送复制指令，请重试"
  case clipboardBusy = "剪贴板正在更新，请稍后重试"
}

extension Clipboard {
  func sendUnrecordedCopy(
    to target: pid_t?, ownPID: pid_t,
    authorized: () -> Bool, isCurrent: () -> Bool, prepare: (pid_t) -> (() -> Bool)?,
    drain: () -> Void, now: () -> TimeInterval
  ) -> Result<UnrecordedCopy, UnrecordedCopyFailure> {
    guard let target, target != ownPID else { return .failure(.noTarget) }
    guard authorized() else { return .failure(.noPermission) }
    guard let post = prepare(target) else { return .failure(.unavailable) }
    drain()
    guard authorized() else { return .failure(.noPermission) }
    guard isCurrent() else { return .failure(.changedTarget) }
    return postUnrecordedCopy(at: now(), post: post)
  }
}

extension Controller {
  func copyWithoutHistory() {
    guard !test else { return }
    let workspace = NSWorkspace.shared
    let app = workspace.frontmostApplication
    var window: AXUIElement?
    func sameFrontApp() -> Bool {
      guard let app else { return false }
      return app.isActive && !app.isTerminated && workspace.frontmostApplication == app
        && !panel.isVisible && !dialog
    }
    let result = clip.sendUnrecordedCopy(
      to: panel.isVisible || dialog ? nil : app?.processIdentifier,
      ownPID: NSRunningApplication.current.processIdentifier,
      authorized: { Recipient.authorized },
      isCurrent: {
        guard let app, sameFrontApp() else { return false }
        if let window {
          guard let current = Recipient.focused(app), CFEqual(window, current) else { return false }
        }
        return true
      },
      prepare: { pid in
        if let app { window = Recipient.focused(app) }
        guard let down = CGEvent(
            keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
          let up = CGEvent(
            keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return nil }
        down.flags = .maskCommand
        up.flags = .maskCommand
        return {
          guard sameFrontApp() else { return false }
          down.postToPid(pid)
          up.postToPid(pid)
          return true
        }
      }, drain: { self.poll() }, now: { ProcessInfo.processInfo.systemUptime })
    switch result {
    case .success(let copy): watchUnrecordedCopy(copy)
    case .failure(let reason): toast(reason.rawValue)
    }
  }

  func observeCopyWithoutHistory() -> Bool {
    guard let status = clip.observeUnrecordedCopy(at: ProcessInfo.processInfo.systemUptime)
    else { return false }
    if !test {
      switch status {
      case .waiting: break
      case .copied: toast("剪贴板已更新，轻贴已跳过记录", duration: 0.8)
      case .timedOut: toast("复制超时，延迟到达的内容可能被记录")
      }
    }
    return status == .waiting
  }

  private func watchUnrecordedCopy(_ copy: UnrecordedCopy) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
      guard let self, self.clip.unrecordedCopy === copy else { return }
      if self.observeCopyWithoutHistory() { self.watchUnrecordedCopy(copy) }
    }
  }
}
