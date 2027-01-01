/// The way up from a focused field to the web page it is in.
///
/// It runs on the main thread, where every key press passes too, so it stops when its time is up. It then says where to go
/// on: a page that was not reached is not the same as no page, because a site Tabbit is turned off for must stay unread.
enum WebAreaWalk {
    enum Step<Node> {
        case webArea
        case parent(Node)
        /// Nothing above, or the element is gone.
        case top
        /// The app did not answer in time.
        case noAnswer
    }

    enum Result<Node> {
        case found(Node)
        /// Not in a web page (an address bar).
        case none
        /// Out of time, or too deep for one read: go on from here at the next one.
        case unfinished(Node)
    }

    static func up<Node>(
        from start: Node, maxDepth: Int, hasTimeLeft: () -> Bool, step: (Node) -> Step<Node>
    ) -> Result<Node> {
        var node = start
        for _ in 0..<maxDepth {
            guard hasTimeLeft() else { return .unfinished(node) }
            switch step(node) {
            case .webArea: return .found(node)
            case .parent(let parent): node = parent
            case .top: return .none
            case .noAnswer: return .unfinished(node)
            }
        }
        return .unfinished(node)
    }
}
