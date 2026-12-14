import ApplicationServices

/// Decides whether a focused element is a text input Tabbit can work with.
enum FieldEditability {
    static let textRoles: Set<String> = [
        kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXSearchFieldSubrole,
    ]

    /// Roles whose value is settable but that are not text (sliders, pickers, buttons…).
    static let nonTextRoles: Set<String> = [
        kAXSliderRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXIncrementorRole,
        kAXColorWellRole, kAXButtonRole, kAXMenuButtonRole, kAXDisclosureTriangleRole, kAXScrollBarRole,
        "AXDateTimeArea", kAXTimeFieldRole, kAXDateFieldRole,
    ]

    /// - Parameters:
    ///   - hasEditableAncestor: the element carries `AXEditableAncestor` (web `contenteditable` content).
    ///   - hasSelectedRange: the element reports `AXSelectedTextRange`.
    ///   - isValueSettable: asked last, because it costs one more round trip.
    static func isEditable(
        role: String?,
        subrole: String?,
        hasEditableAncestor: Bool,
        hasSelectedRange: Bool,
        isValueSettable: () -> Bool
    ) -> Bool {
        if let role, textRoles.contains(role) { return true }
        if let subrole, textRoles.contains(subrole) { return true }
        if hasEditableAncestor { return true }
        if let role, nonTextRoles.contains(role) || role == AXExtraAttribute.webAreaRole { return false }
        return hasSelectedRange && isValueSettable()
    }
}
