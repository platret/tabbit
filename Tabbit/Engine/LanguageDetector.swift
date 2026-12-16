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

    private static func hasEnoughLetters(_ sample: String) -> Bool {
        var letters = 0
        for character in sample where character.isLetter {
            letters += 1
            if letters >= minimumLetters { return true }
        }
        return false
    }
}

/// The language of each field, decided once and then kept, so the prompt header (and the model's cache behind it)
/// stays the same while the user types. Remembers only which field, how long its text was and the result,
/// never the text.
@MainActor
final class LanguageDetector {
    /// While the language is not known yet, the text has to grow this much before it is looked at again.
    static let recheckGrowth = 20

    private struct FieldLanguage {
        var pid: pid_t
        var element: AXUIElement
        var elementHash: CFHashCode
        /// The length of the text before the caret when the language was decided (or last looked for).
        var length: Int
        /// nil while undecided.
        var language: WritingLanguage?
    }

    private var current: FieldLanguage?
    private let detect: (String) -> WritingLanguage?

    init(detect: @escaping (String) -> WritingLanguage? = LanguageDetection.detect(_:)) {
        self.detect = detect
    }

    /// The language written in `field`, or nil while it cannot be told.
    func language(for field: FieldSnapshot) -> WritingLanguage? {
        let length = field.textBeforeCaret.count
        if let known = current, isSameField(known, field), length >= known.length {
            if let language = known.language { return language }
            if length - known.length < Self.recheckGrowth { return nil }
        }
        // Another field, a field whose text got shorter than before (a message sent, the text cleared), or
        // enough new text to try again.
        let language = detect(field.textBeforeCaret)
        current = FieldLanguage(pid: field.pid, element: field.element, elementHash: CFHash(field.element),
                                length: length, language: language)
        return language
    }

    /// Starts over, e.g. when the caret may have moved to another field.
    func forget() {
        current = nil
    }

    private func isSameField(_ known: FieldLanguage, _ field: FieldSnapshot) -> Bool {
        known.pid == field.pid && known.elementHash == CFHash(field.element) && CFEqual(known.element, field.element)
    }
}
