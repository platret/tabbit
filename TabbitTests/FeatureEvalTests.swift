import XCTest
@testable import Tabbit

/// Opt-in measurements with the real model (`TABBIT_FEATURE_EVAL=1`, `TABBIT_FEATURE_EVAL_MODEL` = a GGUF): suggestions in
/// the middle of a line, word lists, synonyms, and what writing instructions change. Prints `[midline]`, `[list]`, `[numbers]`,
/// `[synonyms]` and `[instructions]` lines. `TABBIT_FEATURE_EVAL_OUT`: a JSON file with every mid-line case.
final class FeatureEvalTests: XCTestCase {
    private static let environment = ProcessInfo.processInfo.environment

    private func makeBackend() async throws -> LlamaBackend {
        try XCTSkipUnless(Self.environment["TABBIT_FEATURE_EVAL"] == "1", "Set TABBIT_FEATURE_EVAL=1 to run")
        let url = Self.environment["TABBIT_FEATURE_EVAL_MODEL"].map { URL(fileURLWithPath: $0) }
            ?? ModelStore.defaultModelsFolder.appendingPathComponent("gemma-4-E2B-it-Q4_K_M.gguf")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Model file not on this Mac")
        let entry = ModelCatalog.entries.first { $0.fileName == url.lastPathComponent }
        let backend = LlamaBackend(modelURL: url, promptBuilder: .forDownloadedModel(id: entry?.id ?? ""))
        if entry?.isBase == true { backend.thresholds = .base }
        backend.readsTextBelowCaret = entry.map { ModelCatalog.modelsReadingBelowCaret.contains($0.id) } ?? false
        if let id = entry?.id, SynonymFit.modelIDs.contains(id) { backend.synonymFit = SynonymFit.limit }
        try await backend.prepare()
        return backend
    }

    private func text(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
        var text = ""
        for try await piece in stream { text += piece }
        return text
    }

    private func request(_ prefix: String, _ suffix: String = "", language: WritingLanguage? = nil, instructions: String = "") -> CompletionRequest {
        CompletionRequest(prefix: prefix, suffix: suffix, context: nil, vocabulary: [], language: language, swissSpelling: true,
                          maxWords: 6, appName: "Notes", writerName: "Alex", instructions: instructions)
    }

    // MARK: Mid-line

    private struct MidLineCase: Codable {
        var split: String
        var prefix: String
        var suffix: String
        /// The words taken out; empty when nothing is missing, so any suggestion is wrong.
        var missing: String
        var setting = ""
        var shown = ""
        var fit: Float?
        var ms = 0.0
    }

    /// One to three words taken out of each sentence, and one place where nothing is missing; the caret right after a word
    /// and after its space.
    private static func midLineCases(_ sentences: [(split: String, text: String)]) -> [MidLineCase] {
        sentences.enumerated().flatMap { index, sentence -> [MidLineCase] in
            let words = sentence.text.split(separator: " ").map(String.init)
            guard words.count >= 7 else { return [] }
            return [1 + index % 3, 0].flatMap { count -> [MidLineCase] in
                let start = 2 + (index * 5 + (count == 0 ? 2 : 0)) % (words.count - count - 3)
                let before = words[..<start].joined(separator: " ")
                let missing = words[start..<(start + count)].joined(separator: " ")
                let after = words[(start + count)...].joined(separator: " ")
                return [MidLineCase(split: sentence.split, prefix: before + " ", suffix: after, missing: missing),
                        MidLineCase(split: sentence.split, prefix: before, suffix: " " + after, missing: missing)]
            }
        }
    }

    func testMidLine() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "quality-eval", withExtension: "json"))
        let replays = try JSONDecoder().decode(EvalFixture.self, from: Data(contentsOf: fixture)).replays ?? []
        let known = replays.flatMap { $0.text.split(whereSeparator: \.isNewline) }
            .flatMap { $0.replacingOccurrences(of: ". ", with: ".\n").split(separator: "\n") }
        let cases = Self.midLineCases(known.map { ("tune", String($0)) } + Self.freshSentences.map { ("heldout", $0) })

        let normal = backend.thresholds
        var settings: [(String, SuggestionPolicy.Thresholds)] = [("app", normal)]
        for (cap, extra) in [(2, Float(0.15)), (4, 0.15), (4, 0), (4, -0.1)] {
            var setting = normal
            setting.midLineCap = cap
            setting.midLineExtra = extra
            setting.midLineSilent = [.sentenceStart]
            setting.midLineFit = -.greatestFiniteMagnitude
            settings.append(("cap\(cap)extra\(extra)", setting))
        }
        var results: [MidLineCase] = []
        let trace = TraceBox()
        backend.traceSink = { trace.set($0) }
        for (name, setting) in settings {
            backend.thresholds = setting
            for var item in cases {
                trace.set(nil)
                let start = Date()
                let raw = try await text(backend.complete(request(item.prefix, item.suffix)))
                item.ms = Date().timeIntervalSince(start) * 1000
                item.shown = CompletionCleaner.clean(raw, prefix: item.prefix, suffix: item.suffix)?.text ?? ""
                item.fit = trace.get()?.fit
                item.setting = name
                results.append(item)
            }
        }
        for split in ["tune", "heldout"] {
            for (name, setting) in settings {
                let mine = results.filter { $0.split == split && $0.setting == name }
                for fit in setting.midLineFit == nil ? [Float?.none] : [-100, 0, 0.25, 0.5, 1, 1.5, 2, 3].map(Optional.some) {
                    print("[midline] \(split) \(name) fit≥\(fit.map { "\($0)" } ?? "off") \(Self.summary(mine, fit: fit))")
                }
            }
        }
        if let out = Self.environment["TABBIT_FEATURE_EVAL_OUT"] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
            try encoder.encode(results).write(to: URL(fileURLWithPath: out))
        }
    }

    private static func summary(_ cases: [MidLineCase], fit: Float?) -> String {
        func words(_ text: String) -> [String] {
            text.lowercased().split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        }
        let gaps = cases.filter { !$0.missing.isEmpty }, whole = cases.filter(\.missing.isEmpty)
        func isShown(_ item: MidLineCase) -> Bool { !item.shown.isEmpty && (fit.map { (item.fit ?? 0) >= $0 } ?? true) }
        let shown = gaps.filter(isShown)
        let first = shown.filter { words($0.shown).first == words($0.missing).first }.count
        let exact = shown.filter { words($0.shown) == words($0.missing) }.count
        let ms = cases.map(\.ms).sorted()
        return "gaps \(gaps.count) shown \(shown.count) firstRight \(first) exact \(exact) | nothing missing \(whole.count) shown \(whole.filter(isShown).count)"
            + " | median \(Int(ms[ms.count / 2])) ms, p95 \(Int(ms[ms.count * 95 / 100])) ms"
    }

    private final class TraceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var trace: CompletionTrace?
        func set(_ new: CompletionTrace?) { lock.withLock { trace = new } }
        func get() -> CompletionTrace? { lock.withLock { trace } }
    }

    private static let freshSentences = [
        "The plumber said he can only come on Wednesday morning before nine.",
        "I left your umbrella next to the door so you can grab it later.",
        "Please check that the invoice has the right address before you pay it.",
        "Our train was delayed because of a broken signal near the station.",
        "She asked whether we still need the projector for the workshop.",
        "If the weather stays nice we could have lunch in the park.",
        "The new version loads much faster but the search is still slow.",
        "Could you send me the photos from the trip when you get home?",
        "He forgot to turn off the oven and the cake was completely burnt.",
        "We should ask the neighbours before we cut down the old tree.",
        "The meeting room is booked until noon so we have to wait outside.",
        "My sister is moving into a bigger flat at the end of the month.",
        "The library is closed on Sundays but you can return books anytime.",
        "I would rather take the bus than look for a parking space.",
        "Wir haben gestern den ganzen Abend an der Präsentation gearbeitet.",
        "Kannst du mir bitte die Adresse von deinem Zahnarzt schicken?",
        "Der Drucker im zweiten Stock funktioniert seit heute Morgen nicht mehr.",
        "Ich habe leider keine Zeit, weil ich am Abend noch lernen muss.",
        "Die Prüfung war schwieriger als gedacht, aber ich habe ein gutes Gefühl.",
        "Wenn es morgen regnet, bleiben wir zu Hause und schauen einen Film.",
        "Bitte denk daran, die Fenster zu schliessen, bevor du gehst.",
        "Nous avons réservé une table pour quatre personnes à vingt heures.",
        "Je voulais te demander si tu as encore besoin de mon vélo.",
        "Le magasin est fermé demain à cause du jour férié.",
        "Ho dimenticato le chiavi in ufficio e devo tornare indietro subito.",
        "Puoi mandarmi la ricetta della torta che hai portato ieri sera?",
        "Mañana tengo que levantarme temprano porque sale el avión a las siete.",
        "No encontré el libro que me recomendaste en ninguna tienda.",
    ]

    // MARK: Word list without a suggestion

    /// At every space of the fresh sentences: where nothing is suggested, how often a list would come up, and how often the
    /// word really typed is on it.
    func testBareWordList() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let chances: [Float] = [0, 0.2, 0.3, 0.4, 0.5, 0.6]
        var places = 0, silent = 0
        var listed = chances.map { _ in 0 }, right = chances.map { _ in 0 }
        for sentence in Self.freshSentences {
            let words = sentence.split(separator: " ").map(String.init)
            for count in 2..<words.count {
                let request = request(words[..<count].joined(separator: " ") + " ")
                places += 1
                guard CaretPosition.classify(prefix: request.prefix, suffix: "").kind != .sentenceStart,
                      try await text(backend.complete(request)).isEmpty else { continue }
                silent += 1
                let typed = words[count].trimmingCharacters(in: .punctuationCharacters).lowercased()
                for (index, chance) in chances.enumerated() {
                    var list: [String] = []
                    for try await word in backend.wordChoices(request, minChance: chance) { list.append(word) }
                    guard list.count > 1 else { continue }
                    listed[index] += 1
                    if list.contains(where: { SwissSpelling.applied(to: $0.trimmingCharacters(in: .whitespaces)).lowercased() == typed }) { right[index] += 1 }
                    if chance == 0.5 { print("[list] \(request.prefix)→ \(list.joined(separator: " |")) (typed: \(typed))") }
                }
            }
        }
        for (index, chance) in chances.enumerated() {
            print("[list] chance≥\(chance): places \(places), silent \(silent), listed \(listed[index]), right word on it \(right[index])")
        }
    }

    // MARK: Word list where a number comes next

    /// What was typed before the caret, and after it.
    private static let numberPlaces = [
        ("The train leaves tomorrow at ", "7:45."),
        ("Our daughter turned ", "6 last week."),
        ("it costs about ", "20 francs"),
        ("The meeting starts at ", "10 and should be over by noon."),
        ("I was born in ", "1998 in a small town near the lake."),
        ("The flat is on the third floor and has ", "4 rooms."),
        ("My flight lands at ", "18:20, can you pick me up?"),
        ("The recipe says to bake it for ", "45 minutes."),
        ("Please call me back on ", "079 555 01 23."),
        ("We drove almost ", "300 kilometres yesterday."),
        ("The new phone has a battery of ", "5000 mAh."),
        ("She lives at Park Street ", "12, right next to the bakery."),
        ("The shop closes at ", "6 today, so hurry up."),
        ("About ", "80 people signed up for the course."),
        ("Sales went up by ", "12 percent compared to last year."),
        ("You can find the figures on page ", "34 of the report."),
        ("He ran the marathon in under ", "4 hours."),
        ("The invoice is due within ", "30 days."),
        ("Das Treffen beginnt um ", "14 Uhr."),
        ("Der Zug fährt morgen um ", "8:15 ab Gleis drei."),
        ("Unsere Tochter wird am Samstag ", "5 Jahre alt."),
        ("Die Miete beträgt ", "1450 Franken im Monat."),
        ("Ich bin seit ", "2019 bei dieser Firma."),
        ("Das Paket wiegt ungefähr ", "3 Kilo."),
        ("Wir treffen uns um ", "19 Uhr vor dem Kino."),
        ("Der Kuchen muss ", "50 Minuten in den Ofen."),
        ("Meine Nummer ist ", "078 555 44 11."),
        ("Das Konzert ist am ", "12. Mai in Zürich."),
        ("Die Wohnung hat ", "80 Quadratmeter und einen Balkon."),
        ("Der Laden schliesst heute schon um ", "17 Uhr."),
        ("Es haben sich etwa ", "60 Leute angemeldet."),
        ("Die Lösung steht auf Seite ", "27 im Buch."),
        ("Der Umsatz ist um ", "8 Prozent gestiegen."),
        ("Das Velo kostet neu fast ", "900 Franken."),
        ("Wir wohnen an der Bahnhofstrasse ", "14 im zweiten Stock."),
        ("Bei uns sind es heute ", "28 Grad."),
        ("Le train part demain à ", "8 h 30."),
        ("Ma fille a eu ", "7 ans la semaine dernière."),
        ("Le billet coûte environ ", "25 euros."),
        ("La riunione comincia alle ", "15 in punto."),
        ("Mio figlio ha compiuto ", "10 anni ieri."),
        ("Il biglietto costa circa ", "30 euro."),
        ("El tren sale mañana a las ", "9 de la mañana."),
        ("Mi hermana cumple ", "30 años este sábado."),
        ("La entrada cuesta unos ", "15 euros."),
    ]

    private static let wordPlaces = [
        ("Thanks for your ", "message, I will look into it."),
        ("I will send you the ", "file this evening."),
        ("We are looking forward to ", "seeing you again."),
        ("Can you please let me ", "know if that works?"),
        ("The weather was really ", "nice on the weekend."),
        ("I think we should talk to ", "Sarah about it first."),
        ("The meeting was moved to ", "Thursday because of the holiday."),
        ("My brother is coming to visit in ", "March."),
        ("She has been working on the ", "report since this morning."),
        ("I left my keys at ", "home again."),
        ("We arrive in the ", "evening and leave on Sunday."),
        ("He told me that the ", "shop is already closed."),
        ("The new office is close to ", "the station."),
        ("I have ", "a question about the last invoice."),
        ("Do you want to have ", "lunch together tomorrow?"),
        ("It took me a while to ", "understand what he meant."),
        ("We need to buy ", "milk and some bread."),
        ("The kids are playing in ", "the garden."),
        ("Let me check with my ", "manager and get back to you."),
        ("I am sorry for the ", "late reply."),
        ("The bus was late, so I had to ", "walk home."),
        ("This is the best ", "pizza I have ever had."),
        ("Could you turn down the ", "music a little?"),
        ("They decided to sell the ", "house after all."),
        ("I was at ", "the dentist this morning."),
        ("The film was longer than ", "expected."),
        ("We should meet on ", "Friday to finish the slides."),
        ("She is almost ", "finished with her thesis."),
        ("There were ", "too many people at the party."),
        ("The package should arrive ", "tomorrow."),
        ("I usually get up at ", "dawn to feed the horses."),
        ("He works for ", "a small company in Bern."),
        ("If you have any questions, feel ", "free to ask."),
        ("The price includes ", "breakfast and parking."),
        ("Vielen Dank für deine ", "Nachricht."),
        ("Ich schicke dir die ", "Unterlagen heute Abend."),
        ("Wir freuen uns auf ", "euren Besuch."),
        ("Kannst du mir bitte ", "sagen, wann du kommst?"),
        ("Das Wetter war am Wochenende ", "wirklich schön."),
        ("Ich glaube, wir sollten mit ", "Anna darüber reden."),
        ("Die Sitzung wurde auf ", "Donnerstag verschoben."),
        ("Mein Bruder kommt im ", "März zu Besuch."),
        ("Sie arbeitet seit ", "heute Morgen an dem Bericht."),
        ("Ich habe den Schlüssel zu ", "Hause vergessen."),
        ("Wir kommen am ", "Abend an und fahren am Sonntag zurück."),
        ("Er hat mir gesagt, dass der ", "Laden schon zu ist."),
        ("Das neue Büro liegt in der Nähe ", "vom Bahnhof."),
        ("Ich habe ", "eine Frage zur letzten Rechnung."),
        ("Wollen wir morgen zusammen ", "essen gehen?"),
        ("Es hat eine Weile gedauert, bis ", "ich es verstanden habe."),
        ("Wir müssen noch ", "Milch und Brot kaufen."),
        ("Die Kinder spielen im ", "Garten."),
        ("Ich frage meine ", "Chefin und melde mich wieder."),
        ("Entschuldige die ", "späte Antwort."),
        ("Der Bus hatte Verspätung, deshalb musste ich ", "laufen."),
        ("Das ist die beste ", "Pizza, die ich je gegessen habe."),
        ("Kannst du die ", "Musik etwas leiser machen?"),
        ("Sie haben das ", "Haus doch verkauft."),
        ("Ich war heute Morgen beim ", "Zahnarzt."),
        ("Der Film war länger als ", "erwartet."),
        ("Wir treffen uns am ", "Freitag für die Präsentation."),
        ("Sie ist fast ", "fertig mit ihrer Arbeit."),
        ("Es waren ", "viel zu viele Leute an der Party."),
        ("Das Paket sollte ", "morgen ankommen."),
        ("Um ", "Himmels willen, was ist passiert?"),
        ("Er arbeitet bei ", "einer kleinen Firma in Bern."),
        ("Wenn du Fragen hast, melde ", "dich einfach."),
        ("Im Preis ist das ", "Frühstück inbegriffen."),
        ("Merci beaucoup pour votre ", "message."),
        ("Je vous envoie le ", "document ce soir."),
        ("On se voit ", "demain devant le cinéma."),
        ("J'ai oublié mes clés à la ", "maison."),
        ("Elle travaille depuis ", "ce matin sur le rapport."),
        ("Nous avons ", "besoin de lait et de pain."),
        ("La réunion est reportée à ", "jeudi."),
        ("Grazie mille per il tuo ", "messaggio."),
        ("Ti mando il ", "documento stasera."),
        ("Ci vediamo ", "domani davanti al cinema."),
        ("Ho dimenticato le chiavi a ", "casa."),
        ("La riunione è spostata a ", "giovedì."),
        ("Dobbiamo comprare ", "il latte e il pane."),
        ("Il film era più lungo del ", "previsto."),
        ("Muchas gracias por tu ", "mensaje."),
        ("Te mando el ", "documento esta noche."),
        ("Nos vemos ", "mañana delante del cine."),
        ("He olvidado las llaves en ", "casa."),
        ("La reunión se ha movido al ", "jueves."),
        ("Tenemos que comprar ", "leche y pan."),
    ]

    /// Written after the first limit was measured, to check the final one.
    private static let freshNumberPlaces = [
        ("My grandfather turns ", "80 next month."),
        ("The bus leaves at ", "6:40 from the main square."),
        ("The repair will cost around ", "350 francs."),
        ("Our office opens at ", "8 on weekdays."),
        ("She has worked here since ", "2015 and knows everyone."),
        ("The bridge is almost ", "200 metres long."),
        ("Turn the oven up to ", "180 degrees."),
        ("We still have about ", "15 minutes until it starts."),
        ("The class has ", "24 students this year."),
        ("Mein Opa wird nächsten Monat ", "80 Jahre alt."),
        ("Der Bus fährt um ", "6:40 am Hauptplatz ab."),
        ("Die Reparatur kostet rund ", "350 Franken."),
        ("Das Büro öffnet um ", "8 Uhr."),
        ("Das Haus wurde im Jahr ", "1932 gebaut."),
        ("Die Brücke ist fast ", "200 Meter lang."),
        ("Den Ofen auf ", "180 Grad vorheizen."),
        ("Wir haben noch etwa ", "15 Minuten Zeit."),
        ("In der Klasse sind ", "24 Schüler."),
        ("Le magasin ferme à ", "19 h."),
        ("Il fait environ ", "30 degrés aujourd'hui."),
        ("Il negozio chiude alle ", "19 di sera."),
        ("Mia nonna ha ", "85 anni."),
        ("La tienda cierra a las ", "20 h."),
        ("El libro tiene ", "320 páginas."),
    ]

    private static let freshWordPlaces = [
        ("I just got back from ", "the gym."),
        ("Could we move our call to ", "tomorrow morning?"),
        ("The soup needs a bit more ", "salt."),
        ("She plays the ", "piano every evening."),
        ("My parents live near ", "the airport."),
        ("I finished the book in ", "one evening because it was so good."),
        ("We are running out of ", "coffee."),
        ("The teacher was happy with ", "our presentation."),
        ("He was born in ", "Italy but grew up here."),
        ("The game starts at ", "noon, so be there early."),
        ("Please water the ", "plants while I am away."),
        ("I have been waiting for ", "your answer."),
        ("The new neighbours seem ", "friendly."),
        ("It is about ", "time we fixed the roof."),
        ("The dog ran after ", "the ball."),
        ("You should try the ", "cake, it is great."),
        ("I can help you with ", "the move on Saturday."),
        ("They got married in ", "spring."),
        ("Ich komme gerade vom ", "Sport."),
        ("Können wir das Gespräch auf ", "morgen verschieben?"),
        ("Der Suppe fehlt noch etwas ", "Salz."),
        ("Sie spielt jeden Abend ", "Klavier."),
        ("Meine Eltern wohnen beim ", "Flughafen."),
        ("Ich habe das Buch an ", "einem Abend gelesen."),
        ("Wir haben keinen ", "Kaffee mehr."),
        ("Der Lehrer war mit ", "unserem Vortrag zufrieden."),
        ("Er ist in ", "Italien geboren."),
        ("Das Spiel beginnt am ", "Mittag."),
        ("Bitte giess die ", "Pflanzen, solange ich weg bin."),
        ("Ich warte seit ", "gestern auf deine Antwort."),
        ("Die neuen Nachbarn sind ", "nett."),
        ("Es geht um ", "das Dach."),
        ("Der Hund rannte dem ", "Ball nach."),
        ("Du musst den ", "Kuchen probieren."),
        ("Ich helfe dir beim ", "Umzug am Samstag."),
        ("Sie haben im ", "Frühling geheiratet."),
        ("Je rentre du ", "travail."),
        ("Il manque un peu de ", "sel dans la soupe."),
        ("Mes parents habitent près de ", "l'aéroport."),
        ("Le chien court après ", "le ballon."),
        ("Sono appena tornato dal ", "lavoro."),
        ("Mia sorella suona il ", "pianoforte."),
        ("I miei genitori abitano vicino ", "all'aeroporto."),
        ("Ti aiuto con ", "il trasloco."),
        ("Acabo de volver del ", "trabajo."),
        ("A la sopa le falta un poco de ", "sal."),
        ("Mis padres viven cerca del ", "aeropuerto."),
        ("Te ayudo con ", "la mudanza."),
    ]

    /// How often the list stays away before a number, and how often it is lost before a word, for `WordChoiceSearch.numberChance`.
    ///
    /// Written down before measuring: only places with a list of at least 2 words without the limit count. The limit is
    /// picked on `numberPlaces` and `wordPlaces` (`pick`) and must take away at least 90 % of the lists before numbers and at most 5 %
    /// of those before words, with both Gemma 4 E2B. Of the limits that do, the middle one is taken; if none does, the one
    /// with the largest share gone minus share lost, both models added up. The fresh places
    /// (`check`) are printed only for the limit in use.
    func testNumbersAheadOfTheWordList() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let limits: [Float] = [0.01, 0.02, 0.03, 0.05, 0.07, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5]
        func list(_ request: CompletionRequest, limit: Float, minChance: Float = 0) async throws -> [String] {
            backend.maxNumberChance = limit
            var words: [String] = []
            for try await word in backend.wordChoices(request, minChance: minChance) { words.append(word) }
            return words
        }
        /// As in the app: with a suggestion its next word leads, without one the words have to be likely together.
        func isListed(_ request: CompletionRequest, limit: Float) async throws -> Bool {
            let suggestion = try await text(backend.complete(request))
            guard !suggestion.isEmpty else { return try await list(request, limit: limit, minChance: 0.5).count > 1 }
            let first = WordChunker.nextChunk(of: suggestion).trimmingCharacters(in: .whitespaces)
            guard first.first?.isNumber != true else { return false }
            return try await list(request, limit: limit).contains { $0.trimmingCharacters(in: .whitespaces) != first }
        }
        for (kind, pick, check) in [("number", Self.numberPlaces, Self.freshNumberPlaces), ("word", Self.wordPlaces, Self.freshWordPlaces)] {
            for (half, places) in [("pick", pick), ("check", check)] {
                let requests = places.map { request($0.0) }
                var listed: [(request: CompletionRequest, words: [String])] = []
                for request in requests {
                    let words = try await list(request, limit: .infinity)
                    if words.count > 1 { listed.append((request, words)) }
                }
                for limit in half == "pick" ? limits : [WordChoiceSearch.numberChance] {
                    var gone = 0
                    for (request, words) in listed {
                        let isGone = try await list(request, limit: limit).isEmpty
                        if isGone { gone += 1 }
                        // Every wrong place, for the limit in use.
                        if limit == WordChoiceSearch.numberChance, isGone != (kind == "number") {
                            print("[numbers] \(half) \(kind) \(isGone ? "lost" : "kept"): \(request.prefix)→ \(words.joined(separator: " |"))")
                        }
                    }
                    print("[numbers] \(half) \(kind) limit \(limit): places \(requests.count), listed \(listed.count), gone \(gone)")
                }
                guard half == "check" else { continue }
                var before = 0, after = 0
                for request in requests {
                    if try await isListed(request, limit: .infinity) { before += 1 }
                    if try await isListed(request, limit: WordChoiceSearch.numberChance) { after += 1 }
                }
                print("[numbers] check \(kind) places as in the app: \(places.count), listed without the limit \(before), with it \(after)")
            }
        }
    }

    // MARK: Synonyms

    func testSynonyms() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        for (before, word, after) in [
            ("The new design looks ", "nice", " on my phone."), ("We need to ", "fix", " this before the release."),
            ("This is a ", "big", " problem for the team."), ("I'm really ", "tired", " after the trip."),
            ("She gave a very ", "clear", " explanation."), ("Can you ", "help", " me with the form?"),
            ("The results were ", "surprising", "."), ("He ", "walked", " home in the rain."),
            ("Please ", "get back to", " me by Friday."), ("Das war ein ", "schöner", " Abend."),
            ("Wir haben ein ", "grosses", " Haus gefunden."), ("Kannst du mir das bitte ", "erklären", "?"), ("Das ", "Treffen", " war lang."),
            ("Ich freue mich auf eine ", "baldige", " Antwort."), ("Il a une ", "grande", " maison."), ("La ", "réunion", " commence à dix heures."),
            ("Ho una ", "domanda", " per te."), ("Es una ", "buena", " idea."), ("Me ", "gusta", " mucho este libro."),
            ("Wir müssen das ", "schnell", " lösen."), ("Ich habe die ", "Aufgabe", " verstanden."),
            ("Sie ", "arbeitet", " an einem neuen Projekt."), ("C'est une ", "bonne", " idée."),
            ("Je suis ", "content", " de te voir."), ("È stata una ", "bella", " giornata."),
            ("Tenemos que ", "terminar", " el informe hoy."), ("El problema es ", "difícil", "."),
        ] {
            let request = try XCTUnwrap(Synonyms.request(selection: word, before: before, after: after))
            let start = Date()
            let answer = try await text(backend.synonyms(request))
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            print("[synonyms] \(word) → \(Synonyms.parse(answer, for: request, swissSpelling: true).joined(separator: ", ")) (\(ms) ms)")
        }
    }

    // MARK: Instructions

    func testInstructions() async throws {
        let backend = try await makeBackend()
        defer { backend.unload() }
        let normal = backend.thresholds
        for (note, prefix) in [
            ("I work as a nurse in a children's hospital.", "Tomorrow I have to start early because the "),
            ("I work as a nurse in a children's hospital.", "I spent the whole day with my "),
            ("I'm a frontend developer, mostly React.", "I'm still working on the "),
            ("I'm a frontend developer, mostly React.", "This week I learned how to write a "),
            ("I study law in Vienna.", "On Monday I have an exam in "),
            ("I run a small bakery with my brother.", "We are looking for someone who can help with the "),
            ("I always sign off with Cheers.", "Let me know if that works for you.\n\nC"),
            ("I never use exclamation marks. I write short and direct.", "Thanks for the quick reply, "),
            ("I write British English.", "What is your favourite "),
            ("I say hey, never dear.", "H"),
        ] {
            let plain = try await text(backend.complete(request(prefix)))
            let noted = try await text(backend.complete(request(prefix, instructions: note)))
            print("[instructions] \(note) | \(prefix.replacingOccurrences(of: "\n", with: "⏎"))| without: \(plain) | with: \(noted)")
            // What the model would say without any limits, to see whether the note reaches it at all.
            backend.thresholds = .permissive
            let anyPlain = try await text(backend.complete(request(prefix)))
            let anyNoted = try await text(backend.complete(request(prefix, instructions: note)))
            backend.thresholds = normal
            print("[instructions] unlimited | without: \(anyPlain) | with: \(anyNoted)")
        }
    }
}
