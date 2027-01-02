import Foundation

/// A word the user selected, with the sentence it stands in.
struct SynonymRequest: Equatable {
    var word: String
    var sentence: String
    /// The sentence up to the word and from behind it on. Empty for the examples in the prompt.
    var before = ""
    var after = ""
}

/// The prompt for synonyms and the reading of the answer.
enum Synonyms {
    static let maxTokens = 48
    /// How many are listed. Of the words a longer list added, about a third were wrong with both Gemma 4 E2B models. Keeping
    /// only words the model was sure of did not help enough: strict limits left hardly any, looser ones a fifth or more wrong.
    static let maxListed = 5
    private static let maxWords = 3
    private static let maxLength = 40
    private static let maxSentenceLength = 300

    /// For a model that only continues text: it goes on with the list for the last sentence. Examples in the sentence's own
    /// language keep the answer in that language and in the same form of the word.
    static func prompt(_ request: SynonymRequest) -> String {
        let language = LanguageDetection.bestGuess(request.sentence) ?? .english
        return examples[language, default: []].map { question(SynonymRequest(word: $0.word, sentence: $0.sentence)) + " \($0.synonyms)\n\n" }
            .joined() + question(request)
    }

    private static let examples: [WritingLanguage: [(sentence: String, word: String, synonyms: String)]] = [
        .english: [
            ("The food was good and the staff were friendly.", "good", "great, tasty, excellent, delicious, lovely"),
            ("She quickly finished the report.", "quickly", "rapidly, swiftly, promptly, speedily, hastily"),
            ("We need to look into the problem.", "look into", "investigate, examine, explore, check, analyse"),
            ("He bought a new car.", "bought", "purchased, got, acquired, ordered, picked up"),
        ],
        .german: [
            ("Das ist ein wichtiger Punkt für unser Team.", "wichtiger", "zentraler, wesentlicher, entscheidender, bedeutender, relevanter"),
            ("Wir haben ein Problem mit dem Server.", "Problem", "Anliegen, Hindernis, Fehler, Ärgernis, Defekt"),
            ("Er kauft morgen ein neues Auto.", "kauft", "holt, besorgt, bestellt, ersteht, erwirbt"),
            ("Sie hat eine gute Antwort gegeben.", "gute", "passende, kluge, treffende, tolle, überzeugende"),
        ],
        .french: [
            ("Merci pour ton aide, c'était très utile.", "utile", "précieux, pratique, bénéfique, profitable, efficace"),
            ("Elle a trouvé une belle maison.", "belle", "jolie, magnifique, superbe, charmante, splendide"),
            ("Nous devons finir le travail ce soir.", "finir", "terminer, achever, conclure, boucler, compléter"),
            ("Il y a une erreur dans le texte.", "erreur", "faute, coquille, inexactitude, incohérence, anomalie"),
        ],
        .italian: [
            ("Dobbiamo iniziare il progetto domani.", "iniziare", "cominciare, avviare, lanciare, intraprendere, aprire"),
            ("Ha comprato una macchina nuova.", "nuova", "recente, moderna, fiammante, diversa, attuale"),
            ("È un problema importante per noi.", "importante", "rilevante, significativo, serio, fondamentale, essenziale"),
            ("Il lavoro è finito.", "lavoro", "compito, incarico, progetto, impegno, mestiere"),
        ],
        .spanish: [
            ("Fue un viaje bonito con mis amigos.", "bonito", "hermoso, lindo, precioso, agradable, encantador"),
            ("Ella tiene una casa grande.", "grande", "enorme, amplia, espaciosa, inmensa, gigantesca"),
            ("Vamos a empezar la reunión ahora.", "empezar", "comenzar, iniciar, abrir, arrancar, emprender"),
            ("Hay un error en el texto.", "error", "fallo, defecto, equívoco, descuido, desliz"),
        ],
    ]

    static let system = """
    You are a thesaurus. For a word in a sentence, reply with up to 5 words that can take its place in that sentence: \
    same language, same grammatical form, same meaning. Reply with the words only, separated by commas.
    """

    static func question(_ request: SynonymRequest) -> String {
        "Sentence: \(request.sentence)\nWord: \(request.word)\nSynonyms that fit the sentence:"
    }

    /// The request for a selection, or nil when it is not a word or a short phrase (at most three words).
    static func request(selection: String, before: String, after: String) -> SynonymRequest? {
        let word = selection.trimmingCharacters(in: .whitespaces)
        guard word.filter(\.isLetter).count >= 3, word.count <= maxLength,
              word.split(separator: " ").count <= maxWords,
              word.allSatisfy({ $0.isLetter || $0 == " " || $0 == "-" || $0 == "'" || $0 == "’" }),
              // Part of a word, an acronym or a link: nothing to swap.
              selection.first?.isLetter != true || before.last?.isLetter != true && before.last?.isNumber != true,
              selection.last?.isLetter != true || after.first?.isLetter != true && after.first?.isNumber != true,
              word != word.uppercased() else { return nil }
        let start = before.suffix(maxSentenceLength / 2).split(omittingEmptySubsequences: false, whereSeparator: endsSentence).last ?? ""
        let end = after.prefix(maxSentenceLength / 2).split(omittingEmptySubsequences: false, whereSeparator: endsSentence).first ?? ""
        let sentence = (start + selection + end).trimmingCharacters(in: .whitespaces) + "."
        let space = selection.last == " " ? " " : ""
        return SynonymRequest(word: word, sentence: sentence, before: start.trimmingCharacters(in: .whitespaces), after: space + end + ".")
    }

    /// The words of the answer's first line that can take the word's place, in order.
    static func parse(_ answer: String, for request: SynonymRequest, swissSpelling: Bool) -> [String] {
        let line = answer.split(whereSeparator: \.isNewline).first ?? ""
        var seen: Set<String> = []
        var words: [String] = []
        for part in line.split(whereSeparator: isSeparator) {
            var synonym = part.trimmingCharacters(in: CharacterSet.letters.inverted)
            if swissSpelling { synonym = SwissSpelling.applied(to: synonym) }
            guard canReplace(synonym, in: request), seen.insert(synonym.lowercased()).inserted else { continue }
            words.append(TypoDetector.matchingCase(of: request.word, applied: synonym))
            if words.count == maxListed { break }
        }
        return words
    }

    static func isSeparator(_ character: Character) -> Bool { ",;".contains(character) }

    static func canReplace(_ synonym: String, in request: SynonymRequest) -> Bool {
        let selected = Set(SuggestionGuard.words(request.word))
        return synonym.count >= 2 && synonym.count <= maxLength && synonym.split(separator: " ").count <= maxWords
            // "me gusta" for "gusta", or "me encanta" where the sentence already has the "me".
            && synonym.range(of: request.word, options: .caseInsensitive) == nil
            && (!synonym.contains(" ")
                || Set(SuggestionGuard.words(request.sentence)).subtracting(selected).isDisjoint(with: SuggestionGuard.words(synonym)))
    }

    private static func endsSentence(_ character: Character) -> Bool {
        character.isNewline || CaretPosition.sentenceEnders.contains(character)
    }
}

/// Whether a synonym reads well in its sentence. The model often lists the right word with the wrong ending ("schnelle" for
/// "mit dem schnellen Versand") or a noun of another gender ("das Diskussion"); in the sentence itself it finds both unlikely.
enum SynonymFit {
    /// Set on 80 German sentences with Gemma 4 E2B Base. On 40 others, wrong forms fell from 13 of 80 words to 2 of 58, and 38
    /// of 42 right words stayed. The chat model needs other limits and lost too many right words.
    static let limit: Float = -7.5
    static let modelIDs: Set<String> = ["gemma-4-e2b-base"]
    /// German only: in English, where few forms can be wrong, it dropped too many right words (43 of 52 stayed).
    static let languages: Set<WritingLanguage> = [.german]
    /// How many tokens behind the word are looked at. More changed nothing.
    static let tokens = 6

    /// Log chances of a word in the sentence and of what follows it.
    struct Chances {
        var word: Float
        var after: Float
    }

    /// How much likelier the sentence is than with the writer's own word. The word itself counts half: a rarer word can be right.
    static func score(_ synonym: Chances, own: Chances, listed: Float) -> Float {
        0.5 * (synonym.word - own.word) + (synonym.after - own.after) + listed
    }

    private static let endings = ["en", "em", "er", "es", "e"]

    /// The same adjective with the ending of the selected one, where that stands before a German noun: "schnelle" and "schnell"
    /// for "schnellen" give "schnellen". Not every form is a word; the model decides.
    static func otherForms(of synonym: String, for request: SynonymRequest) -> [String] {
        guard request.word.first?.isLowercase == true, request.after.first(where: { !$0.isWhitespace })?.isUppercase == true,
              let ending = endings.first(where: request.word.hasSuffix) else { return [] }
        let own = endings.first(where: synonym.hasSuffix)
        guard own != ending else { return [] }
        var forms: [String] = []
        if let own, synonym.count - own.count >= 3 { forms.append(synonym.dropLast(own.count) + ending) }
        forms.append(synonym + ending)
        // "dunkel" → "dunklen", "teuer" → "teuren".
        if synonym.count > 3, let last = synonym.last, "lr".contains(last), synonym.dropLast().last == "e" {
            forms.append(synonym.dropLast(2) + String(last) + ending)
        }
        return forms
    }
}
