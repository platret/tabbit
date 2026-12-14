import ApplicationServices

/// A live accessibility element. Attributes are fetched lazily in one batched IPC call, so a node that the
/// collector never visits costs nothing.
final class AXPageNode: PageNode {
    let element: AXUIElement
    private let messagingTimeout: Float
    private lazy var attributes = Attributes(of: element)

    /// `timeout` caps each IPC call to the target app, so a hung app cannot stall the walk.
    init(_ element: AXUIElement, timeout: Float) {
        self.element = element
        messagingTimeout = timeout
        AXUIElementSetMessagingTimeout(element, timeout)
    }

    var role: String { attributes.role }

    var text: String? {
        role == PageRole.staticText ? attributes.value : attributes.title ?? attributes.description
    }

    var frame: CGRect? { attributes.frame }

    func children() -> [AXPageNode] {
        attributes.children.map { AXPageNode($0, timeout: messagingTimeout) }
    }

    func isSameElement(as other: AXPageNode) -> Bool {
        CFEqual(element, other.element)
    }

    /// Role and parent of `element` in one batched call, without the children list: all an upward climb needs.
    static func roleAndParent(of element: AXUIElement, timeout: Float) -> (role: String, parent: AXUIElement?)? {
        var fetched: CFArray?
        let names = [kAXRoleAttribute, kAXParentAttribute] as CFArray
        AXUIElementSetMessagingTimeout(element, timeout)
        guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(), &fetched) == .success,
              let values = fetched as [AnyObject]?, values.count == 2,
              let role = values[0] as? String
        else { return nil }
        return (role, AXRead.element(values[1]))
    }
}

private struct Attributes {
    private static let names = [
        kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
    ] as CFArray

    var role = ""
    var value: String?
    var title: String?
    var description: String?
    var frame: CGRect?
    var children: [AXUIElement] = []

    init(of element: AXUIElement) {
        var fetched: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(element, Self.names, AXCopyMultipleAttributeOptions(), &fetched)
        guard result == .success, let values = fetched as [AnyObject]?, values.count == 7 else { return }

        role = values[0] as? String ?? ""
        value = Self.nonEmptyString(values[1])
        title = Self.nonEmptyString(values[2])
        description = Self.nonEmptyString(values[3])
        if let origin = AXRead.point(values[4]), let size = AXRead.size(values[5]) {
            frame = CGRect(origin: origin, size: size)
        }
        children = AXRead.elements(values[6])
    }

    private static func nonEmptyString(_ value: AnyObject) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }
}

/// Typed reads of raw accessibility values. Missing attributes come back as AXValues of type `.axError`.
private enum AXRead {
    static func point(_ value: AnyObject?) -> CGPoint? {
        var point = CGPoint.zero
        guard let axValue = axValue(value, type: .cgPoint), AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func size(_ value: AnyObject?) -> CGSize? {
        var size = CGSize.zero
        guard let axValue = axValue(value, type: .cgSize), AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    static func element(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func elements(_ value: AnyObject?) -> [AXUIElement] {
        guard let array = value as? [AnyObject] else { return [] }
        return array.compactMap(element)
    }

    private static func axValue(_ value: AnyObject?, type: AXValueType) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        return AXValueGetType(axValue) == type ? axValue : nil
    }
}
