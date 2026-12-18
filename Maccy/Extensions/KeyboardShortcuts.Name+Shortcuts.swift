import KeyboardShortcuts

// Fork defaults follow the author's setup: ⌘D pin, ⌘R delete, ⌘F preview.
extension KeyboardShortcuts.Name {
  static let popup = Self("popup", initial: Shortcut(.c, modifiers: [.command, .shift]))
  static let pin = Self("pin", initial: Shortcut(.d, modifiers: [.command]))
  static let delete = Self("delete", initial: Shortcut(.r, modifiers: [.command]))
  static let togglePreview = Self("togglePreview", initial: Shortcut(.f, modifiers: [.command]))
}
