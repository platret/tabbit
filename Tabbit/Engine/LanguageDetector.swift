import ApplicationServices
import NaturalLanguage

/// Tells which language the text before the caret is written in, among the ones Tabbit knows (`WritingLanguage`).
/// On this Mac, with NaturalLanguage; the text goes nowhere.
enum LanguageDetection {
    /// Only the end of the text counts: the language the user is writing now.
    static let sampleLength = 500
    /// Fewer letters than this ("Hallo", "Merci") say too little to tell.
    static let minimumLetters = 20
    /// How sure the recognizer has to be.
    static let minimumConfidence = 0.80

    /// What a look at a text found.
    enum Finding: Equatable {
        /// Fewer than `minimumLetters` letters: too few to tell.
        case tooFewLetters
        /// Letters enough, but the recognizer is not sure of any one language.
        case unsure
        /// Sure the text is in a language Tabbit does not know (Portuguese, Dutch, …).
        case otherLanguage
        case language(WritingLanguage)

        var language: WritingLanguage? {
            if case .language(let language) = self { return language }
            return nil
        }
    }

    /// The language of the last `sampleLength` characters of `text`, or nil when there is too little text, the
    /// recognizer is not sure enough, or the text is in a language Tabbit does not know (Portuguese, Dutch, …).
    static func detect(_ text: String) -> WritingLanguage? {
        find(text).language
    }

    /// What `detect` sees in `text`, and when it is no language, why not.
    static func find(_ text: String) -> Finding {
        recognize(String(text.suffix(sampleLength)))
    }

    /// The language of a selection as a whole, with the same rules as `detect`. Not just its end: an English mail
    /// that ends in a German disclaimer is still English.
    static func detect(selection: String) -> WritingLanguage? {
        recognize(selection).language
    }

    /// The user's only writing language: every one of their spelling languages (System Settings) is the same one of
    /// Tabbit's, e.g. ["de_CH"] or ["de", "de_CH"]. nil when there are none, several, or one Tabbit does not know.
    /// So only when a spelling language was picked by hand: with the default, "Automatic by Language", macOS lists
    /// every spelling language it has.
    static func onlyLanguage(of spellingLanguages: [String]) -> WritingLanguage? {
        let bases = Set(spellingLanguages.map(SpellingLanguage.base(of:)))
        guard bases.count == 1, let base = bases.first else { return nil }
        return WritingLanguage(rawValue: base)
    }

    private static func recognize(_ sample: String) -> Finding {
        guard hasEnoughLetters(sample) else { return .tooFewLetters }
        // First among all the languages the recognizer knows: held to Tabbit's five only, it would call Portuguese
        // Spanish and Dutch German, and be sure of it.
        let open = NLLanguageRecognizer()
        open.processString(sample)
        guard let dominant = open.dominantLanguage, dominant != .undetermined else { return .unsure }
        guard let language = WritingLanguage(rawValue: dominant.rawValue) else {
            let confidence = open.languageHypotheses(withMaximum: 1)[dominant] ?? 0
            return confidence >= minimumConfidence ? .otherLanguage : .unsure
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = WritingLanguage.allCases.map { NLLanguage(rawValue: $0.rawValue) }
        recognizer.processString(sample)
        guard let best = recognizer.languageHypotheses(withMaximum: 2).max(by: { $0.value < $1.value }),
              best.key == dominant, best.value >= minimumConfidence else { return .unsure }
        return .language(language)
    }

    /// At least `minimumLetters` letters: enough to tell the language.
    static func hasEnoughLetters<Sample: StringProtocol>(_ sample: Sample) -> Bool {
        var letters = 0
        for character in sample where character.isLetter {
            letters += 1
            if letters >= minimumLetters { return true }
        }
        return false
    }
}

/// The language of each field, decided once and then kept, so the prompt header (and the model's cache behind it)
/// stays the same while the user types. Remembers only which field, how long its text was and the result, never the
/// text; for the hint, also the last language of each app (or site) this session, in memory only.
@MainActor
final class LanguageDetector {
    /// While the recognizer is not sure, the text has to grow this much before it is looked at again.
    static let recheckGrowth = 20
    /// How many apps and sites keep their last language for the hint.
    static let rememberedPlaces = 32

    /// A text field: its app's process and its element.
    private struct Field {
        var pid: pid_t
        var element: AXUIElement
        var elementHash: CFHashCode

        init(_ field: FieldSnapshot) {
            pid = field.pid
            element = field.element
            elementHash = CFHash(field.element)
        }

        func matches(_ field: FieldSnapshot) -> Bool {
            pid == field.pid && elementHash == CFHash(field.element) && CFEqual(element, field.element)
        }
    }

    private struct FieldLanguage {
        var field: Field
        /// The length of the text before the caret when the language was decided (or last looked for).
        var length: Int
        var finding: LanguageDetection.Finding
    }

    private struct FieldHint {
        var field: Field
        /// The length of the text before the caret at the last request.
        var length: Int
        var language: WritingLanguage?
        /// Kept for the field from now on: the app's last language answered, the screen said enough to tell, or the
        /// detector found the language.
        var isSettled: Bool
    }

    /// An app, and in a browser the site: a German mail and an English chat can share a browser.
    private struct Place: Equatable {
        var bundleID: String
        var host: String?

        init(_ field: FieldSnapshot) {
            bundleID = field.appBundleID
            host = field.browserHost
        }
    }

    private var current: FieldLanguage?
    private var currentHint: FieldHint?
    /// The language last detected in each app or site this session, newest last. None where the last text was in a
    /// language Tabbit does not know.
    private var lastLanguages: [(place: Place, language: WritingLanguage)] = []
    private let find: (String) -> LanguageDetection.Finding

    init(find: @escaping (String) -> LanguageDetection.Finding = LanguageDetection.find(_:)) {
        self.find = find
    }

    /// The language written in `field`, or nil while it cannot be told.
    func language(for field: FieldSnapshot) -> WritingLanguage? {
        finding(for: field, length: field.textBeforeCaret.count).language
    }

    /// A stand-in for the prompt header while the detector cannot tell the field's language yet: the language last
    /// detected in this app (in a browser, on this site) this session, else the language of the screen context, else
    /// the user's only spelling language. Never for the content rules or the word checks, which wait for the real
    /// language.
    ///
    /// Decided while the field has too few letters to tell (`LanguageDetection.minimumLetters`), and then kept until
    /// the detector is sure: of a language, which takes over (nil here, `language(for:)` has it), or of one Tabbit
    /// does not know, which ends the hint. So the header stays put while the user types, also while the detector is
    /// still unsure. A field first seen with letters enough gets no hint, as before. Decided again in another field
    /// and once the field was cleared (a message sent); a backspace keeps it. Until the app's last language answered
    /// or the screen said enough to tell, it is looked for on each request: screen text that arrives late changes
    /// the header once more.
    func hint(for field: FieldSnapshot, context: String?, spellingLanguages: () -> [String]) -> WritingLanguage? {
        let length = field.textBeforeCaret.count
        let finding = finding(for: field, length: length)
        var known = currentHint.flatMap { hint -> FieldHint? in
            let cleared = Self.wasCleared(field.textBeforeCaret, length: length, since: hint.length)
            return hint.field.matches(field) && !cleared ? hint : nil
        }
        known?.length = length
        switch finding {
        case .language, .otherLanguage:
            // The detector is sure, and its answer is already the field's hint (`finding(for:)`).
            if let known { currentHint = known }
            return nil
        case .unsure:
            currentHint = known ?? FieldHint(field: Field(field), length: length, language: nil, isSettled: true)
            return known?.language
        case .tooFewLetters:
            if let known, known.isSettled {
                currentHint = known
                return known.language
            }
            let remembered = lastLanguage(at: Place(field))
            // A window title alone says too little to tell: the screen text may still come with a later request.
            let screen = context.map { find(ContextAssembler.writtenText(of: $0)) }
            let language = remembered ?? screen?.language ?? LanguageDetection.onlyLanguage(of: spellingLanguages())
            currentHint = FieldHint(field: Field(field), length: length, language: language,
                                    isSettled: remembered != nil || (screen.map { $0 != .tooFewLetters } ?? false))
            return language
        }
    }

    /// Starts over, e.g. when the caret may have moved to another field. The apps' last languages stay.
    func forget() {
        current = nil
        currentHint = nil
    }

    /// The field's language as last looked for, looked for again in another field, when the text got shorter than
    /// when it was decided (a message sent, the text cleared), as soon as there are letters enough to tell, and while
    /// the recognizer is not sure, each time the text has grown by `recheckGrowth`.
    private func finding(for field: FieldSnapshot, length: Int) -> LanguageDetection.Finding {
        let text = field.textBeforeCaret
        if let known = current, known.field.matches(field), length >= known.length {
            switch known.finding {
            case .language:
                return known.finding
            case .tooFewLetters:
                let sample = text.suffix(LanguageDetection.sampleLength)
                if !LanguageDetection.hasEnoughLetters(sample) { return known.finding }
            case .unsure, .otherLanguage:
                if length - known.length < Self.recheckGrowth { return known.finding }
            }
        }
        let finding = find(text)
        current = FieldLanguage(field: Field(field), length: length, finding: finding)
        // Once the detector is sure, the field's hint is what it found, should the text get too short to tell again:
        // the language, or no line for one Tabbit does not know. Then the app's earlier language is no hint for the
        // next message either.
        switch finding {
        case .language(let language):
            remember(language, at: Place(field))
            currentHint = FieldHint(field: Field(field), length: length, language: language, isSettled: true)
        case .otherLanguage:
            lastLanguages.removeAll { $0.place == Place(field) }
            currentHint = FieldHint(field: Field(field), length: length, language: nil, isSettled: true)
        case .tooFewLetters, .unsure:
            break
        }
        return finding
    }

    /// The field was cleared, as after a message was sent: its text got shorter than at the last request and is one
    /// word at most. A backspace in a sentence is no new message.
    private static func wasCleared(_ text: String, length: Int, since lastLength: Int) -> Bool {
        length < lastLength && !text.contains(where: \.isWhitespace)
    }

    private func lastLanguage(at place: Place) -> WritingLanguage? {
        lastLanguages.last { $0.place == place }?.language
    }

    private func remember(_ language: WritingLanguage, at place: Place) {
        lastLanguages.removeAll { $0.place == place }
        lastLanguages.append((place, language))
        if lastLanguages.count > Self.rememberedPlaces {
            lastLanguages.removeFirst(lastLanguages.count - Self.rememberedPlaces)
        }
    }
}
