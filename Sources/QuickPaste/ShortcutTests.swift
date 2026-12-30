import AppKit
import Carbon

func shortcutKeyEvent(
  _ keyCode: Int, _ modifiers: NSEvent.ModifierFlags, window: NSWindow? = nil,
  type: NSEvent.EventType = .keyDown, repeating: Bool = false
) throws -> NSEvent {
  guard let event = NSEvent.keyEvent(
    with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
    windowNumber: window?.windowNumber ?? 0, context: nil, characters: "",
    charactersIgnoringModifiers: "", isARepeat: repeating, keyCode: UInt16(keyCode))
  else { throw Failure("missing shortcut event") }
  return event
}

func checkShortcuts(_ root: URL) throws {
  let suite = "shortcut-tests." + uuid()
  let prefs = UserDefaults(suiteName: suite)!
  defer { prefs.removePersistentDomain(forName: suite) }
  let open = ShortcutAction.open
  let next = ShortcutAction.next
  let copy = ShortcutAction.copyWithoutHistory
  func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags) -> Shortcut {
    Shortcut(UInt16(code), modifiers)
  }
  try require(
    open.shortcut(in: prefs) == key(kVK_ANSI_V, [.shift, .command])
      && next.shortcut(in: prefs) == key(kVK_ANSI_V, [.option, .command])
      && copy.shortcut(in: prefs) == key(kVK_ANSI_C, [.control, .command]),
    "default hotkeys")
  prefs.set("m", forKey: "hot")
  prefs.set("J", forKey: "next")
  try require(
    open.shortcut(in: prefs) == key(kVK_ANSI_M, [.shift, .command])
      && next.shortcut(in: prefs) == key(kVK_ANSI_J, [.option, .command]),
    "migrate legacy letter settings")
  open.save(nil, in: prefs)
  next.save(key(kVK_LeftArrow, .command), in: prefs)
  let reloaded = UserDefaults(suiteName: suite)!
  try require(
    open.shortcut(in: reloaded) == nil
      && next.shortcut(in: reloaded)?.display == "⌘←"
      && prefs.string(forKey: "hot") == "m", "persist clear and replacement over legacy values")
  prefs.set([kVK_ANSI_B, 0], forKey: copy.preferenceKey)
  try require(copy.shortcut(in: prefs) == nil, "stored bare key never registers")
  prefs.set([kVK_ANSI_C, Int(NSEvent.ModifierFlags.command.rawValue)], forKey: copy.preferenceKey)
  try require(copy.shortcut(in: prefs) == nil, "stored editing shortcut never registers")
  try require(key(kVK_Space, [.control, .function]).display == "⌃空格", "named key and normalized flags")
  try require(
    key(kVK_ANSI_1, [.control, .shift]).problem == nil
      && key(kVK_ANSI_Slash, [.option, .command]).problem == nil
      && key(kVK_ANSI_V, .shift).problem != nil,
    "numbers, punctuation and invalid modifiers")

  let model = try Controller(root: root.appendingPathComponent("shortcuts"), test: true)
  defer {
    model.io.sync {}
    model.clip.board.releaseGlobally()
  }
  let original = model.shortcut(open)
  model.settings = true
  model.beginShortcutRecording(open, modifiers: [])
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_Command, .command, type: .flagsChanged))
      && model.shortcutRecording?.modifiers == .command && model.shortcut(open) == original,
    "live modifier feedback without saving")
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_ANSI_C, .command))
      && model.shortcutRecording?.problem?.contains("编辑") == true && model.shortcut(open) == original,
    "protect standard editing combinations")
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_ANSI_V, [.option, .command]))
      && model.shortcutRecording?.problem?.contains(next.title) == true && model.shortcut(open) == original,
    "reject duplicate shortcut while queue is empty")
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_ANSI_C, [.control, .command]))
      && model.shortcutRecording?.problem?.contains(copy.title) == true && model.shortcut(open) == original,
    "reject duplicate clipboard shortcut")
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_LeftArrow, .command, repeating: true))
      && model.shortcut(open) == original, "ignore held key repeats")
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_Escape, []))
      && model.shortcutRecording == nil && model.shortcut(open) == original && model.settings,
    "Escape cancels recording without closing settings")
  model.beginShortcutRecording(open, modifiers: [])
  try require(
    model.recordShortcutEvent(try shortcutKeyEvent(kVK_LeftArrow, .command))
      && model.shortcut(open) == key(kVK_LeftArrow, .command) && model.shortcutRecording == nil,
    "commit modified arrow key")
  model.beginShortcutRecording(next, modifiers: [])
  model.settings = false
  try require(
    model.shortcutRecording == nil && model.shortcut(next) == key(kVK_ANSI_V, [.option, .command]),
    "closing settings cancels the recording")
  model.clearShortcut(open)
  try require(model.shortcut(open) == nil && model.shortcutMenuSuffix(open).isEmpty, "clear updates menu")
  try require(
    try !model.recordShortcutEvent(shortcutKeyEvent(kVK_ANSI_C, .command)),
    "unrelated keystrokes pass through outside recording")
  print("PASS hotkey defaults / migration / clear / conflicts / recording events and cancellation")
}
