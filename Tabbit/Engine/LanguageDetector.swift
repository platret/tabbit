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

    /// The language of the last `sampleLength` characters of `text`, or nil when there is too little text, the
    /// recognizer is not sure enough, or the text is in a language Tabbit does not know (Portuguese, Dutch, …).
    static func detect(_ text: String) -> WritingLanguage? {
        recognize(String(text.suffix(sampleLength)))
    }

    /// The language of a selection as a whole, with the same rules as `detect`. Not just its end: an English mail
    /// that ends in a German disclaimer is still English.
    static func detect(selection: String) -> WritingLanguage? {
        recognize(selection)
    }

    /// The user's only writing language: every one of their spelling languages (System Settings) is the same one of
    /// Tabbit's, e.g. ["de_CH"] or ["de", "de_CH"]. nil when there are none, several, or one Tabbit does not know.
    static func onlyLanguage(of spellingLanguages: [String]) -> WritingLanguage? {
        let bases = Set(spellingLanguages.map(SpellingLanguage.base(of:)))
        guard bases.count == 1, let base = bases.first else { return nil }
        return WritingLanguage(rawValue: base)
    }

    private static func recognize(_ sample: String) -> WritingLanguage? {
        guard hasEnoughLetters(sample) else { return nil }
        // First among all the languages the recognizer knows: held to Tabbit's five only, it would call Portuguese
        // Spanish and Dutch German, and be sure of it.
        let open = NLLanguageRecognizer()
        open.processString(sample)
        guard let dominant = open.dominantLanguage, let language = WritingLanguage(rawValue: dominant.rawValue) else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = WritingLanguage.allCases.map { NLLanguage(rawValue: $0.rawValue) }
        recognizer.processString(sample)
        guard let best = recognizer.languageHypotheses(withMaximum: 2).max(by: { $0.value < $1.value }),
              best.key == dominant, best.value >= minimumConfidence else { return nil }
        return language
    }

    /// At least `minimumLetters` letters: enough to tell the language.
    static func hasEnoughLetters(_ sample: String) -> Bool {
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
    /// While the language is not known yet, the text has to grow this much before it is looked at again.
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
        /// nil while undecided.
        var language: WritingLanguage?
    }

    private struct FieldHint {
        var field: Field
        /// The length of the text before the caret at the last look.
        var length: Int
        var language: WritingLanguage?
        /// Kept for the field from now on: the app's last language answered, or the screen context was in.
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
    /// The language last detected in each app or site this session, newest last.
    private var lastLanguages: [(place: Place, language: WritingLanguage)] = []
    private let detect: (String) -> WritingLanguage?

    init(detect: @escaping (String) -> WritingLanguage? = LanguageDetection.detect(_:)) {
        self.detect = detect
    }

    /// The language written in `field`, or nil while it cannot be told.
    func language(for field: FieldSnapshot) -> WritingLanguage? {
        let length = field.textBeforeCaret.count
        if let known = current, known.field.matches(field), length >= known.length {
            if let language = known.language { return language }
            if length - known.length < Self.recheckGrowth { return nil }
        }
        // Another field, a field whose text got shorter than before (a message sent, the text cleared), or
        // enough new text to try again.
        let language = detect(field.textBeforeCaret)
        current = FieldLanguage(field: Field(field), length: length, language: language)
        if let language { remember(language, at: Place(field)) }
        return language
    }

    /// A stand-in for the prompt header while the field has too few letters to tell its language
    /// (`LanguageDetection.minimumLetters`): the language last detected in this app (in a browser, on this site)
    /// this session, else the language of the screen context, else the user's only spelling language. nil once there
    /// are enough letters: from then on only `language(for:)` counts, as before. Never for the content rules or the
    /// word checks, which wait for the real language.
    ///
    /// Decided once per field, so the header stays put while the user types. Decided again in another field and when
    /// the text gets shorter (a message sent, the text cleared). Until the app's last language answered or the context
    /// was in, it is looked for on each request: context that arrives late changes the header anyway.
    func hint(for field: FieldSnapshot, context: String?, spellingLanguages: () -> [String]) -> WritingLanguage? {
        let length = field.textBeforeCaret.count
        let enoughLetters = LanguageDetection.hasEnoughLetters(field.textBeforeCaret)
        if var known = currentHint, known.field.matches(field), length >= known.length, known.isSettled {
            known.length = length
            currentHint = known
            return enoughLetters ? nil : known.language
        }
        guard !enoughLetters else {
            currentHint = FieldHint(field: Field(field), length: length, language: nil, isSettled: false)
            return nil
        }
        let remembered = lastLanguage(at: Place(field))
        let language = remembered
            ?? context.flatMap { detect(ContextAssembler.writtenText(of: $0)) }
            ?? LanguageDetection.onlyLanguage(of: spellingLanguages())
        currentHint = FieldHint(field: Field(field), length: length, language: language,
                                isSettled: remembered != nil || context != nil)
        return language
    }

    /// Starts over, e.g. when the caret may have moved to another field. The apps' last languages stay.
    func forget() {
        current = nil
        currentHint = nil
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
