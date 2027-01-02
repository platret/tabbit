import AppKit

/// The practice lessons in onboarding, in order. Each teaches one key with a scripted suggestion, so the
/// playground works before any permission is granted or any model is downloaded.
enum PlaygroundLesson: Int, CaseIterable, Identifiable {
    case word, line, undo, typo, tone

    var id: Int { rawValue }

    /// The short name on the lesson chips.
    var title: String {
        switch self {
        case .word: return tr("One word")
        case .line: return tr("The rest")
        case .undo: return tr("Undo")
        case .typo: return tr("Typos")
        case .tone: return tr("Tone")
        }
    }

    var next: PlaygroundLesson? { PlaygroundLesson(rawValue: rawValue + 1) }
}

/// The keys the playground listens for: the user's real bindings.
struct PlaygroundKeys: Equatable {
    var acceptWord: KeyCombo
    var acceptAll: KeyCombo
    var undo: KeyCombo
    /// The rewrite hotkey, or nil when the user cleared it.
    var rewrite: KeyCombo?

    static let defaults = PlaygroundKeys(acceptWord: .tab, acceptAll: .grave, undo: .escape,
                                         rewrite: KeyCombo(keyCode: 50, modifiers: NSEvent.ModifierFlags.option.rawValue))

    /// The key the current lesson asks for, for the glowing keycap hint.
    func expected(for lesson: PlaygroundLesson) -> KeyCombo? {
        switch lesson {
        case .word, .typo: return acceptWord
        case .line: return acceptAll
        case .undo: return undo
        case .tone: return rewrite
        }
    }

    private static let relevant: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    /// True when a key press is exactly `combo` (Caps Lock and Fn ignored), like the engine's own matcher.
    static func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, _ combo: KeyCombo?) -> Bool {
        guard let combo else { return false }
        return keyCode == combo.keyCode
            && modifiers.intersection(relevant) == combo.modifierFlags.intersection(relevant)
    }
}

/// What happened after a key press, so the bunny can react.
enum PlaygroundEvent: Equatable {
    /// One word moved from ghost text into the field.
    case acceptedWord(lessonDone: Bool)
    /// The rest of the suggestion moved into the field.
    case acceptedLine
    /// The last accept was taken back. Like the app, nothing is offered in its place: no means no.
    case undone
    case fixedTypo
    case openedTones
    case closedTones
    case rewrote(RewriteTone)
    /// A key the lesson does not use (the hint wiggles).
    case ignored
}

/// The practice field as a small state machine: committed text, grey ghost text, a pending typo fix, a
/// selected sentence and the tone menu. Deterministic and free of UI, so it is unit-tested.
struct PlaygroundScript: Equatable {
    static var opening: String { tr("Thanks for the notes! I’ll send the") }
    static var suggestion: String { tr(" final draft by Friday.") }
    /// The shorter opening used with a sign-off, so the line still fits the practice field.
    static var signedOpening: String { tr("Thanks! I’ll send the") }

    /// Width of the practice field's text line (the sheet is 638 pt wide with 24 pt padding; a little spare
    /// for the caret).
    static let lineWidth: CGFloat = 570

    /// The name the scripted suggestion signs off with, or nil without one (or when the signed line would
    /// wrap in the practice field: measured, since "WWWWWWW" is far wider than "Illiana").
    static func signOffName(_ firstName: String) -> String? {
        let name = UserName.promptSafe(firstName)
        guard !name.isEmpty, name.count <= 20 else { return nil }
        let line = signedOpening + suggestion + tr(" Best, \(name)")
        let width = (line as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 19)]).width
        return width <= lineWidth ? name : nil
    }
    static var typoBefore: String { tr("Let me know when you ") }
    static var typoWord: String { tr("recieve") }
    static var typoFix: String { tr("receive") }
    static var typoAfter: String { tr(" it.") }
    static var roughSentence: String { tr("hey can u send me the file asap") }

    /// The sentence rewritten in each tone (the real panel asks the model; here it is scripted).
    static func rewrite(_ tone: RewriteTone) -> String {
        switch tone {
        case .professional: return tr("Could you please send me the file as soon as possible?")
        case .casual: return tr("Hey, could you send me the file when you get a sec?")
        case .friendly: return tr("Hi! Would you mind sending me the file soon? Thank you!")
        case .shorter: return tr("Please send the file ASAP.")
        case .longer: return tr("Hi, could you send me the file as soon as you can? I need it to finish my part today.")
        case .fixGrammar: return tr("Hey, can you send me the file ASAP?")
        case .simplify: return tr("Please send me the file soon.")
        }
    }

    private(set) var lesson: PlaygroundLesson = .word
    /// Text already in the field.
    private(set) var committed = ""
    /// Grey suggestion after the caret.
    private(set) var ghost = ""
    /// Text after the typo word (typo lesson only).
    private(set) var trailing = ""
    /// The misspelt word and its fix while the typo suggestion shows.
    private(set) var typo: (wrong: String, right: String)?
    /// The rough sentence is selected (tone lesson).
    private(set) var isSelected = false
    private(set) var tonesOpen = false
    /// The tone last picked in the tone lesson.
    private(set) var pickedTone: RewriteTone?
    /// Lessons the user finished (skipped ones are not in here).
    private(set) var completed: Set<PlaygroundLesson> = []
    /// The user's first name: the suggestion then ends with their sign-off ("… by Friday. Best, Maya").
    private(set) var signOff: String?
    private var undoStack: [String] = []

    init(lesson: PlaygroundLesson = .word, completed: Set<PlaygroundLesson> = [], signOff: String? = nil) {
        self.completed = completed
        self.signOff = signOff
        start(lesson)
    }

    /// What the message starts with.
    var openingText: String { signOff == nil ? Self.opening : Self.signedOpening }
    /// Who the practice message goes to: Sam, unless the user is a Sam too ("To: Sam … Best, Sam").
    var recipient: String { signOff?.caseInsensitiveCompare("Sam") == .orderedSame ? "Jo" : "Sam" }
    /// The scripted ghost text, with the sign-off when there is a name.
    var suggestionText: String { signOff.map { Self.suggestion + tr(" Best, \($0)") } ?? Self.suggestion }

    /// Changes the sign-off; the current lesson starts over with it.
    mutating func sign(as name: String?) {
        guard name != signOff else { return }
        signOff = name
        start(lesson)
    }

    static func == (a: PlaygroundScript, b: PlaygroundScript) -> Bool {
        a.lesson == b.lesson && a.committed == b.committed && a.ghost == b.ghost && a.trailing == b.trailing
            && a.typo?.wrong == b.typo?.wrong && a.typo?.right == b.typo?.right && a.isSelected == b.isSelected
            && a.tonesOpen == b.tonesOpen && a.pickedTone == b.pickedTone && a.completed == b.completed
            && a.undoStack == b.undoStack && a.signOff == b.signOff
    }

    var isLessonDone: Bool { completed.contains(lesson) }

    /// The end of the field the undo key would take back, while the undo lesson waits for it (drawn underlined).
    var pendingUndo: String? {
        guard lesson == .undo, !isLessonDone, let last = undoStack.last, committed.hasSuffix(last) else { return nil }
        return last
    }
    var isFinished: Bool { lesson == PlaygroundLesson.allCases.last && isLessonDone }

    /// Sets the field up for a lesson, whatever happened before (so lessons can be skipped or revisited).
    mutating func start(_ lesson: PlaygroundLesson) {
        self.lesson = lesson
        typo = nil
        trailing = ""
        isSelected = false
        tonesOpen = false
        pickedTone = nil
        undoStack = []
        switch lesson {
        case .word:
            committed = openingText
            ghost = suggestionText
        case .line:
            let first = Self.chunks(of: suggestionText).first ?? ""
            committed = openingText + first
            ghost = String(suggestionText.dropFirst(first.count))
        case .undo:
            let first = Self.chunks(of: suggestionText).first ?? ""
            committed = openingText + suggestionText
            ghost = ""
            undoStack = [first, String(suggestionText.dropFirst(first.count))]
        case .typo:
            committed = Self.typoBefore
            ghost = ""
            typo = (Self.typoWord, Self.typoFix)
            trailing = Self.typoAfter
        case .tone:
            committed = Self.roughSentence
            ghost = ""
            isSelected = true
        }
    }

    /// Handles a key press in the practice field. `keys` are the user's bindings.
    mutating func handle(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, keys: PlaygroundKeys) -> PlaygroundEvent {
        func matches(_ combo: KeyCombo?) -> Bool {
            PlaygroundKeys.matches(keyCode: keyCode, modifiers: modifiers, combo)
        }

        if tonesOpen {
            if keyCode == 53 || matches(keys.rewrite) {          // Esc or the rewrite key again
                tonesOpen = false
                return .closedTones
            }
            if let number = Self.digit(for: keyCode), let tone = RewriteTone(shortcutNumber: number) {
                return pick(tone)
            }
            return .ignored
        }

        switch lesson {
        case .word, .line, .undo:
            if matches(keys.undo), let last = undoStack.popLast() {
                committed.removeLast(last.count)
                ghost = ""
                if lesson == .undo { completed.insert(.undo) }
                return .undone
            }
            if matches(keys.acceptWord), let chunk = Self.chunks(of: ghost).first {
                committed += chunk
                ghost.removeFirst(chunk.count)
                undoStack.append(chunk)
                let done = lesson == .word || (lesson == .undo && isLessonDone)
                if lesson == .word { completed.insert(.word) }
                return .acceptedWord(lessonDone: done)
            }
            if matches(keys.acceptAll), !ghost.isEmpty {
                committed += ghost
                undoStack.append(ghost)
                ghost = ""
                if lesson == .line { completed.insert(.line) }
                return .acceptedLine
            }
        case .typo:
            if let fix = typo, matches(keys.acceptWord) || matches(keys.acceptAll) {
                committed += fix.right
                typo = nil
                completed.insert(.typo)
                return .fixedTypo
            }
        case .tone:
            if matches(keys.rewrite) {
                return openTones()
            }
        }
        return .ignored
    }

    /// Opens the tone menu without the key (the on-screen button, or the global rewrite hotkey).
    /// After a rewrite it starts over from the rough sentence, so the key again tries another tone.
    mutating func openTones() -> PlaygroundEvent {
        guard lesson == .tone, !tonesOpen else { return .ignored }
        if pickedTone != nil { reselect() }
        guard isSelected else { return .ignored }
        tonesOpen = true
        return .openedTones
    }

    /// Picks a tone from the open menu: the sentence is rewritten in place.
    mutating func pick(_ tone: RewriteTone) -> PlaygroundEvent {
        guard lesson == .tone else { return .ignored }
        committed = Self.rewrite(tone)
        isSelected = false
        tonesOpen = false
        pickedTone = tone
        completed.insert(.tone)
        return .rewrote(tone)
    }

    /// Lets the user try another tone after a rewrite.
    mutating func reselect() {
        guard lesson == .tone, !tonesOpen else { return }
        committed = Self.roughSentence
        pickedTone = nil
        isSelected = true
    }

    /// The typo fix as it is drawn: kept letters, letters going out, letters coming in. A swapped pair reads
    /// better as one swap ("rec~~ie~~**ei**ve") than as the minimal letter diff, so the common start and end
    /// are kept and everything between is replaced.
    static func typoSegments(wrong: String, right: String) -> [DiffSegment] {
        let a = Array(wrong), b = Array(right)
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var end = 0
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        var segments: [DiffSegment] = []
        if start > 0 { segments.append(DiffSegment(kind: .unchanged, text: String(a[..<start]))) }
        let removed = String(a[start..<(a.count - end)]), added = String(b[start..<(b.count - end)])
        if !removed.isEmpty { segments.append(DiffSegment(kind: .removed, text: removed)) }
        if !added.isEmpty { segments.append(DiffSegment(kind: .added, text: added)) }
        if end > 0 { segments.append(DiffSegment(kind: .unchanged, text: String(a[(a.count - end)...]))) }
        return segments
    }

    /// Splits a suggestion into the pieces Tab takes: a leading space stays with its word.
    static func chunks(of text: String) -> [String] {
        var chunks: [String] = []
        var current = ""
        for character in text {
            if character == " ", !current.trimmingCharacters(in: .whitespaces).isEmpty {
                chunks.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// The number a digit key types (ANSI top row and keypad), 1...9.
    static func digit(for keyCode: UInt16) -> Int? {
        let row: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
                                  83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]
        return row[keyCode]
    }
}
