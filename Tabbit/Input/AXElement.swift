import ApplicationServices
import Foundation

/// Attribute names that have no constant in the SDK headers.
enum AXExtraAttribute {
    static let domIdentifier = "AXDOMIdentifier"
    static let domClassList = "AXDOMClassList"
    static let editableAncestor = "AXEditableAncestor"
    /// Electron's switch for building its accessibility tree without VoiceOver running.
    static let manualAccessibility = "AXManualAccessibility"
    /// The attribute VoiceOver sets; Chromium builds its tree when it sees it.
    static let enhancedUserInterface = "AXEnhancedUserInterface"
    static let webAreaRole = "AXWebArea"
    // Text markers: WebKit and Chromium's caret API for rich editors (no SDK constants).
    static let selectedTextMarkerRange = "AXSelectedTextMarkerRange"
    static let lengthForTextMarkerRange = "AXLengthForTextMarkerRange"
    static let boundsForTextMarkerRange = "AXBoundsForTextMarkerRange"
    static let stringForTextMarkerRange = "AXStringForTextMarkerRange"
    static let previousTextMarker = "AXPreviousTextMarkerForTextMarker"
    static let textMarkerRangeForUnorderedMarkers = "AXTextMarkerRangeForUnorderedTextMarkers"
}

/// A thin, crash-proof wrapper over `AXUIElement`.
/// Every getter returns nil for missing, failing or unexpectedly typed values, because other apps
/// return all kinds of odd things through Accessibility.
struct AXElement {
    let raw: AXUIElement

    static func systemWide() -> AXElement { AXElement(raw: AXUIElementCreateSystemWide()) }
    static func application(_ pid: pid_t) -> AXElement { AXElement(raw: AXUIElementCreateApplication(pid)) }

    var pid: pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(raw, &pid) == .success ? pid : nil
    }

    // MARK: Plain attributes

    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(raw, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ attribute: String) -> String? { AXCast.string(value(attribute)) }
    func element(_ attribute: String) -> AXElement? { AXCast.element(value(attribute)) }

    /// Reads several attributes in one IPC round trip. Missing or failing attributes are left out.
    func values(_ attributes: [String]) -> [String: CFTypeRef] {
        var array: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            raw, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &array)
        guard status == .success, let results = array as [AnyObject]?, results.count == attributes.count else {
            return [:]
        }
        var map: [String: CFTypeRef] = [:]
        for (attribute, result) in zip(attributes, results) where !AXCast.isError(result) {
            map[attribute] = result
        }
        return map
    }

    func isSettable(_ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(raw, attribute as CFString, &settable) == .success && settable.boolValue
    }

    @discardableResult
    func set(_ attribute: String, to value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(raw, attribute as CFString, value)
    }

    // MARK: Parameterized attributes (UTF-16 ranges)

    func parameterized(_ attribute: String, range: Range<Int>) -> CFTypeRef? {
        var cfRange = CFRange(location: range.lowerBound, length: range.count)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else { return nil }
        return parameterized(attribute, parameter: parameter)
    }

    func parameterized(_ attribute: String, parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(raw, attribute as CFString, parameter, &value) == .success
        else { return nil }
        return value
    }

    func string(for range: Range<Int>) -> String? {
        AXCast.string(parameterized(kAXStringForRangeParameterizedAttribute, range: range))
    }

    func bounds(for range: Range<Int>) -> CGRect? {
        AXCast.rect(parameterized(kAXBoundsForRangeParameterizedAttribute, range: range))
    }

    func attributedString(for range: Range<Int>) -> NSAttributedString? {
        parameterized(kAXAttributedStringForRangeParameterizedAttribute, range: range) as? NSAttributedString
    }
}

/// Type-checked conversions from the `CFTypeRef`s Accessibility hands back.
enum AXCast {
    static func isError(_ value: CFTypeRef) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        return AXValueGetType(unsafeDowncast(value, to: AXValue.self)) == .axError
    }

    static func string(_ value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return value as? String
    }

    static func int(_ value: CFTypeRef?) -> Int? {
        guard let value, CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return (value as? NSNumber)?.intValue
    }

    static func strings(_ value: CFTypeRef?) -> [String] {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID(), let array = value as? [AnyObject] else { return [] }
        return array.compactMap { string($0) }
    }

    static func element(_ value: CFTypeRef?) -> AXElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return AXElement(raw: unsafeDowncast(value, to: AXUIElement.self))
    }

    static func elements(_ value: CFTypeRef?) -> [AXElement] {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID(), let array = value as? [AnyObject] else { return [] }
        return array.compactMap { element($0) }
    }

    static func url(_ value: CFTypeRef?) -> URL? {
        guard let value else { return nil }
        if CFGetTypeID(value) == CFURLGetTypeID() { return value as? URL }
        return string(value).flatMap(URL.init(string:))
    }

    static func range(_ value: CFTypeRef?) -> Range<Int>? {
        var cfRange = CFRange()
        guard let axValue = axValue(value, .cfRange), AXValueGetValue(axValue, .cfRange, &cfRange),
              cfRange.location >= 0, cfRange.length >= 0, cfRange.location <= Int.max - cfRange.length
        else { return nil }
        return cfRange.location..<(cfRange.location + cfRange.length)
    }

    static func rect(_ value: CFTypeRef?) -> CGRect? {
        var rect = CGRect.zero
        guard let axValue = axValue(value, .cgRect), AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return rect
    }

    static func point(_ value: CFTypeRef?) -> CGPoint? {
        var point = CGPoint.zero
        guard let axValue = axValue(value, .cgPoint), AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func size(_ value: CFTypeRef?) -> CGSize? {
        var size = CGSize.zero
        guard let axValue = axValue(value, .cgSize), AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    private static func axValue(_ value: CFTypeRef?, _ type: AXValueType) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        return AXValueGetType(axValue) == type ? axValue : nil
    }
}
