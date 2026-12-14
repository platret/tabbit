import KeyboardShortcuts

/// Global hotkeys recorded with KeyboardShortcuts. The accept keys (Tab and `) are not here:
/// they are handled inside the event tap so they can be swallowed only while a suggestion is visible.
extension KeyboardShortcuts.Name {
    static let toggleGlobally = Self("toggleGlobally")
    static let toggleCurrentApp = Self("toggleCurrentApp")
    static let rewriteSelection = Self("rewriteSelection", initial: .init(.backtick, modifiers: [.option]))
}
