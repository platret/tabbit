import XCTest
@testable import Tabbit

/// Opt-in measurements with the real model (`TABBIT_FEATURE_EVAL=1`, `TABBIT_FEATURE_EVAL_MODEL` = a GGUF): suggestions in
/// the middle of a line, synonyms, and what writing instructions change. Prints `[midline]`, `[synonyms]` and
/// `[instructions]` lines. `TABBIT_FEATURE_EVAL_OUT`: a JSON file with every mid-line case.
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
