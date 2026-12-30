import AppKit
import Carbon

enum ShortcutAction: String, CaseIterable {
  case open, next, copyWithoutHistory

  var title: String {
    switch self {
    case .open: "唤起轻贴"
    case .next: "粘贴下一条"
    case .copyWithoutHistory: "复制但不记录"
    }
  }
  var preferenceKey: String { "shortcut." + rawValue }

  func shortcut(in prefs: UserDefaults) -> Shortcut? {
    if let saved = prefs.array(forKey: preferenceKey) as? [Int] {
      if saved.isEmpty { return nil }
      if saved.count == 2, let code = UInt16(exactly: saved[0]),
        Shortcut.keyNames[code] != nil, let bits = UInt(exactly: saved[1])
      {
        let shortcut = Shortcut(code, NSEvent.ModifierFlags(rawValue: bits))
        return shortcut.problem == nil ? shortcut : nil
      }
    }
    return switch self {
    case .open: Shortcut(legacyCode(prefs, key: "hot"), [.shift, .command])
    case .next: Shortcut(legacyCode(prefs, key: "next"), [.option, .command])
    case .copyWithoutHistory: Shortcut(UInt16(kVK_ANSI_C), [.control, .command])
    }
  }

  func save(_ shortcut: Shortcut?, in prefs: UserDefaults) {
    prefs.set(shortcut.map { [Int($0.keyCode), Int($0.modifiers.rawValue)] } ?? [],
      forKey: preferenceKey)
  }

  private func legacyCode(_ prefs: UserDefaults, key: String) -> UInt16 {
    if let letter = prefs.string(forKey: key)?.uppercased(),
      letter.count == 1, letter.first?.isASCII == true, letter.first?.isLetter == true,
      let code = Shortcut.printableKeys.first(where: { $0.value == letter })?.key
    {
      return code
    }
    return UInt16(kVK_ANSI_V)
  }
}

struct Shortcut: Equatable {
  static let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
  let keyCode: UInt16
  let modifiers: NSEvent.ModifierFlags

  init(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) {
    self.keyCode = keyCode
    self.modifiers = modifiers.intersection(Self.modifiers)
  }

  static func symbols(_ modifiers: NSEvent.ModifierFlags) -> String {
    [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
      .filter { modifiers.contains($0.0) }.map { $0.1 }.joined()
  }

  var display: String {
    Self.symbols(modifiers) + (keyName ?? "")
  }

  var problem: String? {
    guard !modifiers.intersection([.control, .option, .command]).isEmpty
    else { return "请同时按住 ⌃、⌥ 或 ⌘ 中至少一个修饰键。" }
    guard Self.keyNames[keyCode] != nil else { return "这个按键不能用作快捷键。" }
    let reserved: Set<String>
    switch modifiers {
    case .command: reserved = ["A", "C", "V", "X", "Y", "Z"]
    case [.shift, .command]: reserved = ["Z"]
    default: return nil
    }
    if [Self.printableKeys[keyCode], keyName].compactMap({ $0 }).contains(where: reserved.contains) {
      return "这个组合用于常用编辑操作，请选择其他快捷键。"
    }
    return nil
  }

  var carbonModifiers: UInt32 {
    [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey),
      (.shift, shiftKey), (.command, cmdKey)]
      .filter { modifiers.contains($0.0) }.reduce(0) { $0 | UInt32($1.1) }
  }

  private var keyName: String? {
    if Self.printableKeys[keyCode] != nil, let translated = translatedKeyName() { return translated }
    return Self.keyNames[keyCode]
  }

  private func translatedKeyName() -> String? {
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      let layout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData),
      let bytes = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(layout).takeUnretainedValue())
    else { return nil }
    var deadKey: UInt32 = 0
    var length = 0
    var characters = [UniChar](repeating: 0, count: 8)
    let result = UCKeyTranslate(
      UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self),
      keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
      OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKey, characters.count, &length, &characters)
    guard result == noErr, length > 0 else { return nil }
    let name = String(decoding: characters.prefix(length), as: UTF16.self)
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      name.rangeOfCharacter(from: .controlCharacters) == nil
    else { return nil }
    return name.uppercased()
  }

  fileprivate static let printableKeys: [UInt16: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
    10: "§", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
    18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
    27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
    37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
    46: "M", 47: ".", 50: "`", 93: "¥", 94: "_",
  ]

  fileprivate static let keyNames = printableKeys.merging([
    36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 65: "小键盘 .", 67: "小键盘 *", 69: "小键盘 +",
    71: "清除", 75: "小键盘 /", 76: "⌤", 78: "小键盘 -", 81: "小键盘 =",
    82: "小键盘 0", 83: "小键盘 1", 84: "小键盘 2", 85: "小键盘 3", 86: "小键盘 4",
    87: "小键盘 5", 88: "小键盘 6", 89: "小键盘 7", 91: "小键盘 8", 92: "小键盘 9",
    96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
    105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
    114: "帮助", 115: "↖", 116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2",
    121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
  ]) { current, _ in current }
}

struct ShortcutRecording {
  let action: ShortcutAction
  var modifiers: NSEvent.ModifierFlags = []
  var problem: String?
}
