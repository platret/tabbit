import ApplicationServices

/// Which web page a field belongs to.
extension AXFocusReader {
    // MARK: Browser host

    enum Page {
        /// nil when the element is in no web page.
        case known(host: String?)
        /// The app did not answer in time. It may be a site Tabbit is turned off for.
        case unknown
    }

    func page(of element: AXElement) -> Page {
        switch findWebArea(containing: element, hasTimeLeft: Self.timer(Self.webAreaBudget)) {
        case .none: return .known(host: nil)
        case .unfinished: return .unknown
        case .found(let webArea):
            let url = webArea.answer(kAXURLAttribute)
            guard url.error != .cannotComplete else { return .unknown }
            return .known(host: AXCast.url(url.value).flatMap(AppCatalog.host(of:)))
        }
    }

    func host(containing element: AXElement) -> String? {
        guard case .known(let host) = page(of: element) else { return nil }
        return host
    }

    func webArea(containing element: AXElement, hasTimeLeft: () -> Bool) -> AXElement? {
        guard case .found(let webArea) = findWebArea(containing: element, hasTimeLeft: hasTimeLeft) else { return nil }
        return webArea
    }

    private func findWebArea(containing element: AXElement, hasTimeLeft: () -> Bool) -> WebAreaWalk.Result<AXElement> {
        if let cache = webAreaCache, CFEqual(cache.element, element.raw) { return .found(cache.webArea) }
        let earlier = webAreaProgress.flatMap { CFEqual($0.element, element.raw) ? $0.node : nil }
        webAreaProgress = nil
        var result = Self.walkUp(from: earlier ?? element, hasTimeLeft: hasTimeLeft)
        // The page can have changed since: only the whole way up tells that there is none.
        if earlier != nil, case .none = result { result = Self.walkUp(from: element, hasTimeLeft: hasTimeLeft) }
        switch result {
        case .found(let webArea): webAreaCache = (element.raw, webArea)
        case .unfinished(let node): webAreaProgress = (element.raw, node)
        case .none: break
        }
        return result
    }

    private static func walkUp(from start: AXElement, hasTimeLeft: () -> Bool) -> WebAreaWalk.Result<AXElement> {
        WebAreaWalk.up(from: start, maxDepth: maxWebAreaDepth, hasTimeLeft: hasTimeLeft) { node in
            let answer = node.answers([kAXRoleAttribute, kAXParentAttribute])
            if answer.error == .cannotComplete { return .noAnswer }
            if AXCast.string(answer.values[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole { return .webArea }
            return AXCast.element(answer.values[kAXParentAttribute]).map { .parent($0) } ?? .top
        }
    }

    private static func timer(_ budget: TimeInterval) -> () -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        return { ProcessInfo.processInfo.systemUptime < deadline }
    }

    /// Breadth-first search with a budget, for when focus is outside the page (e.g. in the address bar).
    func searchWebArea(in root: AXElement) -> AXElement? {
        let hasTimeLeft = Self.timer(Self.webAreaSearchBudget)
        var queue = [root]
        var index = 0
        while index < queue.count, index < Self.maxWebAreaSearch, hasTimeLeft() {
            let node = queue[index]
            index += 1
            let attributes = node.values([kAXRoleAttribute, kAXChildrenAttribute])
            if AXCast.string(attributes[kAXRoleAttribute]) == AXExtraAttribute.webAreaRole { return node }
            queue.append(contentsOf: AXCast.elements(attributes[kAXChildrenAttribute]))
        }
        return nil
    }

    static func host(ofWebArea webArea: AXElement) -> String? {
        AXCast.url(webArea.value(kAXURLAttribute)).flatMap(AppCatalog.host(of:))
    }
}
