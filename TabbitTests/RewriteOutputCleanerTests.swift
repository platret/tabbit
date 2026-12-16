import XCTest
@testable import Tabbit

final class RewriteOutputCleanerTests: XCTestCase {
    private let original = "hey can u send the numbers"

    private func clean(_ raw: String, original: String? = nil, final isFinal: Bool = true) -> String {
        RewriteOutputCleaner.clean(raw, original: original ?? self.original, isFinal: isFinal)
    }

    func testPlainOutputOnlyLosesOuterWhitespace() {
        XCTAssertEqual(clean("  Could you send the numbers?  \n\n"), "Could you send the numbers?")
    }

    func testStripsPreambles() {
        XCTAssertEqual(clean("Here is the rewritten text:\nCould you send the numbers?"), "Could you send the numbers?")
        XCTAssertEqual(clean("Sure! Here’s a more professional version:\n\nCould you send the numbers?"), "Could you send the numbers?")
        XCTAssertEqual(clean("Revised version:\nCould you send the numbers?"), "Could you send the numbers?")
    }

    func testKeepsHeadingsThatAreNotPreambles() {
        let agenda = "Agenda:\n- budget\n- hiring"
        XCTAssertEqual(clean(agenda, original: "agenda:\n- budget\n- hiring"), agenda)
        // A preamble-like first line that the original itself had stays.
        let text = "Here is the plan:\n1. ship"
        XCTAssertEqual(clean(text, original: "Here is the plan:\n1. ship it"), text)
    }

    func testStripsSurroundingQuotes() {
        XCTAssertEqual(clean("\"Could you send the numbers?\""), "Could you send the numbers?")
        XCTAssertEqual(clean("“Could you send the numbers?”"), "Could you send the numbers?")
        XCTAssertEqual(clean("«Pourriez-vous envoyer les chiffres ?»"), "Pourriez-vous envoyer les chiffres ?")
    }

    func testKeepsQuotesThatBelongToTheText() {
        XCTAssertEqual(clean("\"Yes\" and \"no\""), "\"Yes\" and \"no\"")
        XCTAssertEqual(clean("\"Quoted\"", original: "\"quoted\""), "\"Quoted\"")
    }

    func testStripsTextTagsAndCodeFences() {
        XCTAssertEqual(clean("<text>\nCould you send the numbers?\n</text>"), "Could you send the numbers?")
        XCTAssertEqual(clean("```\nCould you send the numbers?\n```"), "Could you send the numbers?")
        let code = "```swift\nlet x = 1\n```"
        XCTAssertEqual(clean(code, original: "```swift\nlet x=1\n```"), code)
    }

    func testStripsTrailingNoteUnlessTheOriginalHadOne() {
        XCTAssertEqual(clean("Could you send the numbers?\n\nNote: I kept the tone polite."), "Could you send the numbers?")
        XCTAssertEqual(clean("Could you send the numbers?\n\n**Note:** I kept the tone polite."), "Could you send the numbers?",
                       "a note in markdown bold")
        let withNote = "Send the numbers.\n\nNote: due Friday."
        XCTAssertEqual(clean(withNote, original: "send numbers\n\nnote: due friday"), withNote)
    }

    func testKeepsInnerFormatting() {
        let list = "Next steps:\n\n- Send the Q3 numbers\n- Book the room\n\nThanks!"
        XCTAssertEqual(clean(list, original: "next steps:\n\n- q3 numbers\n- room\n\nthx"), list)
    }

    // MARK: Streaming

    func testPartialOutputHidesWrappersThatAreStillArriving() {
        XCTAssertEqual(clean("\"Could you", final: false), "Could you")
        XCTAssertEqual(clean("<text>\nCould you send</te", final: false), "Could you send")
        XCTAssertEqual(clean("```", final: false), "")
        XCTAssertEqual(clean("Here is the rewritten text:\nCould", final: false), "Could")
    }

    func testPartialOutputNeverDropsAnUnfinishedFirstLine() {
        XCTAssertEqual(clean("Here is", final: false), "Here is")
    }

    // MARK: Whitespace

    func testRestoresTheOriginalsSurroundingWhitespace() {
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "hello there\n", to: "Hello there."), "Hello there.\n")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "  hi ", to: "Hi"), "  Hi ")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: "hi", to: "Hi"), "Hi")
        XCTAssertEqual(RewriteOutputCleaner.restoringSurroundingWhitespace(of: " \n", to: "Hi"), "Hi")
    }

    // MARK: Translation

    private func cleanTranslation(_ raw: String, into language: WritingLanguage, original: String = "Hi everyone, see you on Friday.",
                                  final isFinal: Bool = true) -> String {
        RewriteOutputCleaner.clean(raw, original: original, isFinal: isFinal, translation: language)
    }

    func testStripsTranslationPreamblesInEveryLanguage() {
        let body = "Hallo zusammen, bis Freitag."
        for preamble in ["Here is the German translation:", "Hier ist die Übersetzung:", "Translation:", "Übersetzung:",
                         "In German:", "Auf Deutsch:"] {
            XCTAssertEqual(cleanTranslation(preamble + "\n" + body, into: .german), body, preamble)
        }
        let french = "Bonjour à tous, à vendredi."
        for preamble in ["Voici la traduction :", "En français :"] {
            XCTAssertEqual(cleanTranslation(preamble + "\n" + french, into: .french), french, preamble)
        }
        XCTAssertEqual(cleanTranslation("Ecco la traduzione:\nCiao a tutti, a venerdì.", into: .italian), "Ciao a tutti, a venerdì.")
        let spanish = "Hola a todos, hasta el viernes."
        for preamble in ["Aquí está la traducción:", "Traducción:"] {
            XCTAssertEqual(cleanTranslation(preamble + "\n" + spanish, into: .spanish), spanish, preamble)
        }
    }

    func testTranslationKeepsHeadingsThatLookLikePreambles() {
        let notes = "Here are the notes from today:\n- Budget"
        XCTAssertEqual(cleanTranslation(notes, into: .english, original: "Hier sind die Notizen von heute:\n- Budget"), notes,
                       "a translated heading is never the original's first line, and it is real text")
        let plan = "Hier ist der Plan:\n1. Start"
        XCTAssertEqual(cleanTranslation(plan, into: .german, original: "Here is the plan:\n1. Start"), plan)
        let course = "Deutschkurs am Montag:\nBitte pünktlich."
        XCTAssertEqual(cleanTranslation(course, into: .german, original: "German class on Monday:\nPlease be on time."), course,
                       "a word that only starts with the language's name is not a preamble")
    }

    func testRewriteModeStripsTranslationTopicsToo() {
        XCTAssertEqual(clean("Translation:\nHallo"), "Hallo")
    }

    func testRewriteModeKeepsARewordedHeadingAboutTranslating() {
        let documents = "Übersetzung der Dokumente:\n- Vertrag\n- Offerte"
        XCTAssertEqual(clean(documents, original: "Übersetzung der Unterlagen:\n- Vertrag\n- Offerte"), documents)
        let schedule = "Translation schedule for Q3:\n- Brochure"
        XCTAssertEqual(clean(schedule, original: "translation plan q3:\n- brochure"), schedule)
    }

    func testRewriteModeKeepsALineAboutTranslatingWhenTheOriginalHasOneLater() {
        let raw = "Please check the translation below:\n- contract.pdf"
        XCTAssertEqual(clean(raw, original: "Hi Anna,\nplease check the translation below:\n- contract.pdf"), raw)
    }

    func testTranslationKeepsTheHeadingWhenTheModelAddsANote() {
        XCTAssertEqual(cleanTranslation("Tarea de español:\n- Leer el capítulo 3\n\nNota del traductor: «homework» se tradujo como «tarea».",
                                        into: .spanish, original: "Spanish homework:\n- Read chapter 3"),
                       "Tarea de español:\n- Leer el capítulo 3")
        let deadlineOriginal = "Translation deadline:\nPlease send it by Friday."
        XCTAssertEqual(cleanTranslation("Übersetzungsfrist:\nBitte bis Freitag schicken.\n\nAnmerkung des Übersetzers: „deadline“ heisst „Frist“.",
                                        into: .german, original: deadlineOriginal),
                       "Übersetzungsfrist:\nBitte bis Freitag schicken.\n\nAnmerkung des Übersetzers: „deadline“ heisst „Frist“.",
                       "the heading stays; the note too, as the original talks about translating")
        XCTAssertEqual(cleanTranslation("Übersetzungsfrist:\nBitte bis Freitag schicken.\nNote: \"deadline\" was translated as \"Frist\".",
                                        into: .german, original: deadlineOriginal),
                       "Übersetzungsfrist:\nBitte bis Freitag schicken.\nNote: \"deadline\" was translated as \"Frist\".",
                       "a note on a single line break is no extra line of text either")
        XCTAssertEqual(cleanTranslation("Hallo.\nNote: \"Hi\" was translated as \"Hallo\".", into: .german, original: "Hi."), "Hallo.",
                       "a note on a single line break goes")
        XCTAssertEqual(cleanTranslation("Ciao.\n\nNota del traduttore: ho tradotto «Hi» con «Ciao».", into: .italian, original: "Hi."),
                       "Ciao.")
    }

    func testTranslationKeepsFillerWordsThatSurviveTranslation() {
        let list = "Ok, ecco la lista:\n- Latte\n- Uova"
        XCTAssertEqual(cleanTranslation(list, into: .italian, original: "Ok, hier die Liste\n- Milch\n- Eier"), list)
        XCTAssertEqual(cleanTranslation("Okay, here it is:\nOk, ecco la lista\n- Latte", into: .italian, original: "Ok, hier die Liste\n- Milch"),
                       "Ok, ecco la lista\n- Latte", "filler that adds a line still goes")
    }

    func testTranslationKeepsAHeadingAboutTranslatingOrTheLanguage() {
        let deadlineOriginal = "Translation deadline:\nPlease send it by Friday."
        let deadline = "Übersetzungsfrist:\nBitte bis Freitag schicken."
        XCTAssertEqual(cleanTranslation(deadline, into: .german, original: deadlineOriginal), deadline)
        XCTAssertEqual(cleanTranslation("Übersetzungsfrist:\nBitte", into: .german, original: deadlineOriginal, final: false),
                       "Übersetzungsfrist:\nBitte", "while streaming too")
        let homework = "Tarea de español:\n- Leer el capítulo 3"
        XCTAssertEqual(cleanTranslation(homework, into: .spanish, original: "Spanish homework:\n- Read chapter 3"), homework)
        let vocabulary = "Vocabulaire français :\n- chat : cat"
        XCTAssertEqual(cleanTranslation(vocabulary, into: .french, original: "French vocabulary:\n- chat: cat"), vocabulary)
        let noted = deadline + "\n\nNote: \"deadline\" was translated as \"Frist\"."
        XCTAssertEqual(cleanTranslation(noted, into: .german, original: deadlineOriginal), noted,
                       "a note about the translation is no extra line of text")
    }

    func testTranslationStripsAPreambleBeforeATranslatedHeading() {
        XCTAssertEqual(cleanTranslation("Hier ist die Übersetzung:\nÜbersetzungsfrist:\nBitte bis Freitag schicken.", into: .german,
                                        original: "Translation deadline:\nPlease send it by Friday."),
                       "Übersetzungsfrist:\nBitte bis Freitag schicken.")
        XCTAssertEqual(cleanTranslation("Auf Deutsch:\n\nTagesordnung:\n- Budget", into: .german, original: "Agenda:\n- budget"),
                       "Tagesordnung:\n- Budget")
        XCTAssertEqual(cleanTranslation("Übersetzung:\nTagesordnung:\n- Budget\n\nNote: I translated \"budget\" literally.",
                                        into: .german, original: "Agenda:\n- budget"),
                       "Tagesordnung:\n- Budget")
    }

    func testTranslationStripsEnglishFillerBeforeAnotherLanguage() {
        XCTAssertEqual(cleanTranslation("Sure! Here you go:\nHallo zusammen, bis Freitag.", into: .german), "Hallo zusammen, bis Freitag.")
        XCTAssertEqual(cleanTranslation("Of course:\nCiao a tutti, a venerdì.", into: .italian), "Ciao a tutti, a venerdì.")
        let plan = "Here's the plan:\n1. Start"
        XCTAssertEqual(cleanTranslation(plan, into: .german, original: "Here is the plan:\n1. Start"), plan,
                       "an English first line in place of the original's heading is not added filler")
    }

    func testStripsATranslationNoteInMarkdownBold() {
        XCTAssertEqual(cleanTranslation("Hallo zusammen.\n\n**Note:** \"Hi everyone\" was translated as \"Hallo zusammen\".",
                                        into: .german), "Hallo zusammen.")
    }

    func testTranslationNotesAreStrippedOnlyWhenTheyTalkAboutTheTranslation() {
        XCTAssertEqual(cleanTranslation("Hallo zusammen.\n\nNote: I translated \"Q3\" literally.", into: .german), "Hallo zusammen.")
        XCTAssertEqual(cleanTranslation("Hallo zusammen.\n\n(Translated from English.)", into: .german), "Hallo zusammen.")
        XCTAssertEqual(cleanTranslation("Hallo.\n\nAnmerkung: Die Übersetzung ist sinngemäss.", into: .german), "Hallo.")
        let roomChange = "Bring a laptop.\n\nNote: The room has changed."
        XCTAssertEqual(cleanTranslation(roomChange, into: .english, original: "Laptop mitbringen.\n\nHinweis: Der Raum hat gewechselt."),
                       roomChange, "a translated note is part of the text")
        let aboutTranslating = "Hello.\n\nNote: please translate the slides."
        XCTAssertEqual(cleanTranslation(aboutTranslating, into: .english, original: "Hallo.\n\nHinweis: Bitte die Folien übersetzen."),
                       aboutTranslating, "kept when the original talks about translating itself")
    }

    func testTranslationKeepsQuotesTheOriginalHad() {
        let quoted = "“I'm coming tomorrow.”"
        XCTAssertEqual(cleanTranslation(quoted, into: .english, original: "„Ich komme morgen.“"), quoted)
        XCTAssertEqual(cleanTranslation("“I'm", into: .english, original: "„Ich komme", final: false), "“I'm")
        XCTAssertEqual(cleanTranslation("\"Hallo zusammen\"", into: .german, original: "Hi everyone"), "Hallo zusammen")
        XCTAssertEqual(cleanTranslation("\"Hallo", into: .german, original: "Hi everyone", final: false), "Hallo")
    }
}
