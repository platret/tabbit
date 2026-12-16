import ApplicationServices
import Foundation

/// What a focused field is for, as far as About me is concerned.
enum FieldPurpose: Equatable, Sendable {
    /// The field asks for one of the user's details.
    case asks(FieldKind)
    /// A search field, or a field about someone else, payment or a username: never the user's details.
    case notMine
    /// Nothing tells: an ordinary text field.
    case unknown
}

/// Tells from a field's own hints what it asks for. Conservative: anything ambiguous is `.unknown`.
///
/// Every hint becomes lower-case words without accents (`SecureFieldDetector.normalizedWords`). People-facing texts
/// (placeholder, title, description, label) are read first; ids and class names (identifier, DOM id, DOM classes)
/// count only when no people-facing text says anything, because sites reuse ids carelessly. A text area, or a text
/// that reads like a question or a writing prompt ("Tell us about your company", "Notes from the phone call"), is
/// free text and never asks for a detail. Pure string work on a dozen short strings: microseconds.
enum FieldKindClassifier {
    /// Where a text comes from: people read labels, ids may glue words together, class names are mostly styling.
    enum Source {
        case text, id, className
    }

    /// `allowsBareName`: a lone "Name" or "Nombre" (without "your") may be the user's name. The engine allows it only
    /// in web pages outside German-speaking sites: in apps it names lists, tags and playlists, and next to a "Vorname"
    /// field a German "Name" is the surname.
    static func classify(_ hints: FieldHints, allowsBareName: Bool = true) -> FieldPurpose {
        if let subrole = hints.subrole, subrole == kAXSearchFieldSubrole || subrole == kAXSecureTextFieldSubrole {
            return .notMine
        }
        let human = [hints.placeholder, hints.title, hints.description, hints.label].compactMap { $0 }
        let humanWords = human.map(SecureFieldDetector.normalizedWords)
        let idWords = [hints.identifier, hints.domIdentifier].compactMap { $0 }.map(SecureFieldDetector.normalizedWords)
        let classWords = hints.domClasses.map(SecureFieldDetector.normalizedWords)

        if humanWords.contains(where: { isNotMine($0, isIdText: false) })
            || (idWords + classWords).contains(where: { isNotMine($0, isIdText: true) }) {
            return .notMine
        }
        // A text area or an editor is for writing, whatever it is called.
        if hints.isTextArea { return .unknown }
        // A label or an id that is about writing ("Company description", "message-body"): free text.
        if (humanWords + idWords).contains(where: isProse) { return .unknown }

        var humanVotes = Set<FieldKind>()
        for (text, words) in zip(human, humanWords) {
            // An example value ("you@example.com", "+41 79 123 45 67") says more than the words in it.
            let vote = valueShape(text).map(Vote.kind) ?? vote(words, source: .text, allowsBareName: allowsBareName)
            switch vote {
            case .ambiguous: return .unknown
            case .kind(let kind): humanVotes.insert(kind)
            case .none: break
            }
        }
        if !humanVotes.isEmpty {
            return humanVotes.count == 1 ? .asks(humanVotes.first!) : .unknown
        }

        var idVotes = Set<FieldKind>()
        let sourced = idWords.map { ($0, Source.id) } + classWords.map { ($0, Source.className) }
        for (words, source) in sourced {
            switch vote(words, source: source, allowsBareName: allowsBareName) {
            case .ambiguous: return .unknown
            case .kind(let kind): idVotes.insert(kind)
            case .none: break
            }
        }
        return idVotes.count == 1 ? .asks(idVotes.first!) : .unknown
    }

    /// Whether a lone "Name" may be the user's name on this page (`classify(_:allowsBareName:)`): only in a web page,
    /// and not on a German-speaking site, where forms ask "Vorname" and "Name" (the surname).
    static func allowsBareName(browserHost: String?) -> Bool {
        guard let host = browserHost?.lowercased() else { return false }
        return !Tables.germanSpeakingDomains.contains { host.hasSuffix("." + $0) }
    }

    // MARK: One text

    enum Vote: Equatable {
        case none
        case kind(FieldKind)
        case ambiguous
    }

    /// What one text says.
    static func vote(_ words: [String], source: Source, allowsBareName: Bool = true) -> Vote {
        guard !words.isEmpty else { return .none }
        let isIdText = source != .text
        // "hide-on-mobile", "grid-cell": styling, not the field's purpose.
        if source == .className, words.contains(where: Tables.layoutWords.contains) { return .none }
        if source == .className, isProse(words) { return .none }
        var consumed = Array(repeating: false, count: words.count)
        var strong = Set<FieldKind>()
        var weak = Set<FieldKind>()
        /// Indices of the words each kind's keys cover.
        var covered: [FieldKind: Set<Int>] = [:]

        for (phrase, kind) in Tables.phrases {
            var start = 0
            while start + phrase.count <= words.count {
                let range = start..<(start + phrase.count)
                if range.allSatisfy({ !consumed[$0] && words[$0] == phrase[$0 - start] }) {
                    range.forEach { consumed[$0] = true }
                    covered[kind, default: []].formUnion(range)
                    strong.insert(kind)
                    start += phrase.count
                } else {
                    start += 1
                }
            }
        }
        for (index, word) in words.enumerated() where !consumed[index] {
            if let kind = Tables.strongWords[word] {
                strong.insert(kind)
                covered[kind, default: []].insert(index)
            } else if let kind = Tables.weakWords[word] ?? (isIdText ? Tables.idOnlyWeakWords[word] : nil) {
                weak.insert(kind)
                covered[kind, default: []].insert(index)
            } else if isIdText {
                for (kind, isStrong) in affixMatches(word) {
                    if isStrong { strong.insert(kind) } else { weak.insert(kind) }
                    covered[kind, default: []].insert(index)
                }
            }
        }

        let wordSet = Set(words)
        for kind in strong.union(weak) where isDisqualified(kind, words: wordSet, isIdText: isIdText) {
            strong.remove(kind)
            weak.remove(kind)
        }

        // "Vorname Nachname", "Nome e cognome": both halves of the name are the whole name.
        if strong.union(weak).isSuperset(of: [.firstName, .lastName]) {
            for kind in [FieldKind.firstName, .lastName] {
                strong.remove(kind)
                weak.remove(kind)
            }
            strong.insert(.fullName)
        }

        /// Words no key covers and that are more than fillers: "Tell", "us", "more" in "Tell us more about your job".
        let allCovered = covered.values.reduce(into: Set<Int>()) { $0.formUnion($1) }
        let extras = words.indices.filter { index in
            let word = words[index]
            return !allCovered.contains(index) && word.count >= 2 && !Tables.fillers.contains(word)
                && !(source == .className && Tables.classFillers.contains(word))
        }

        // A company's address, phone or email may not be the user's. "Company name" is the company; "Company
        // contact name" is a person.
        if strong.contains(.company), strong.count > 1 || weak.contains(where: { !Tables.nameKinds.contains($0) })
            || (source == .text && !weak.isEmpty && !extras.isEmpty) {
            return .ambiguous
        }
        if !strong.isEmpty {
            // "Email or phone": login fields take either, and the email is what people use.
            if strong.isSuperset(of: [.email, .phone]) { strong.remove(.phone) }
            guard strong.count == 1 else { return .ambiguous }
            // A label is a few words; a sentence that mentions a detail does not ask for it. A class name has to be
            // the key and nothing else ("input-email", not "mail-editor").
            switch source {
            case .text where extras.count > Tables.maximumExtraWords: return .none
            case .className where !extras.isEmpty: return .none
            default: return .kind(strong.first!)
            }
        }
        if weak.count > 1 { return .ambiguous }
        // A weak key ("Name", "Address") speaks only when nothing else is said: "Project name" is no name.
        guard let kind = weak.first else { return .none }
        let kindExtras = Tables.weakExtras[kind] ?? []
        let alone = words.indices.allSatisfy { index in
            covered[kind]?.contains(index) == true || Tables.fillers.contains(words[index])
                || kindExtras.contains(words[index]) || (source == .className && Tables.classFillers.contains(words[index]))
        }
        guard alone else { return .none }
        // A lone weak name key ("Name", "Nom", "Nome") with no "your" may name anything but the user.
        if Tables.nameKinds.contains(kind), !allowsBareName, words.allSatisfy({ !Tables.personalWords.contains($0) }) { return .none }
        return .kind(kind)
    }

    /// Words that say the text is for writing, not for a detail.
    private static func isProse(_ words: [String]) -> Bool {
        words.contains(where: Tables.proseWords.contains)
    }

    /// In ids, a glued word that starts or ends with a key of five letters or more ("useremail", "emailaddr",
    /// "custphone"). Short keys ("tel", "org", "zip") only ever match whole words. The rest of the word must not be
    /// a disqualifier ("countrycode", "companyid").
    private static func affixMatches(_ word: String) -> [(FieldKind, Bool)] {
        var matches: [(FieldKind, Bool)] = []
        for (key, kind, isStrong) in Tables.affixKeys where word.count > key.count {
            let rest: Substring
            if word.hasPrefix(key) {
                rest = word.dropFirst(key.count)
            } else if word.hasSuffix(key) {
                rest = word.dropLast(key.count)
            } else {
                continue
            }
            let disqualifiers = Tables.disqualifiers(for: kind)
            if disqualifiers.contains(where: { rest == $0 || (($0.count >= 2) && (rest.hasPrefix($0) || rest.hasSuffix($0))) }) {
                continue
            }
            if !matches.contains(where: { $0.0 == kind }) { matches.append((kind, isStrong)) }
        }
        return matches
    }

    private static func isDisqualified(_ kind: FieldKind, words: Set<String>, isIdText: Bool) -> Bool {
        if !words.isDisjoint(with: Tables.disqualifiers(for: kind)) { return true }
        // "Guest 2 first name", "Teilnehmer 3 E-Mail": another person.
        if !isIdText, Tables.numberedPersonKinds.contains(kind), !words.isDisjoint(with: Tables.otherPersonNumbers) {
            return true
        }
        // "Street number", "Hausnummer": only the number. "Strasse und Hausnummer": both.
        if kind == .street, !words.isDisjoint(with: Tables.streetNumberWords), words.isDisjoint(with: Tables.conjunctions) {
            return true
        }
        return false
    }

    // MARK: Someone else, search, payment

    private static func isNotMine(_ words: [String], isIdText: Bool) -> Bool {
        guard !words.isEmpty else { return false }
        // Mail's "To:" field, in five languages.
        if !isIdText, words.count == 1, Tables.toWords.contains(words[0]) { return true }
        if words.contains(where: Tables.notMineWords.contains) { return true }
        for phrase in Tables.notMinePhrases where words.count >= phrase.count {
            for start in 0...(words.count - phrase.count) where Array(words[start..<(start + phrase.count)]) == phrase {
                return true
            }
        }
        if isIdText {
            return words.contains { word in
                Tables.notMineAffixes.contains { word.count > $0.count && (word.hasPrefix($0) || word.hasSuffix($0)) }
            }
        }
        return false
    }

    // MARK: Example values

    /// A people-facing text that is an example value: an email address, a link or a phone number.
    static func valueShape(_ text: String) -> FieldKind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace)
        if tokens.contains(where: isEmailShaped) { return .email }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http") || lower.hasPrefix("www.") { return .website }
        if isPhoneShaped(trimmed) { return .phone }
        return nil
    }

    private static func isEmailShaped(_ token: Substring) -> Bool {
        let token = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]<>\"'“”«»,;"))
        guard let at = token.firstIndex(of: "@"), at != token.startIndex else { return false }
        let domain = token[token.index(after: at)...]
        guard let dot = domain.lastIndex(of: "."), dot != domain.startIndex else { return false }
        return domain.index(after: dot) < domain.endIndex
    }

    private static let phoneCharacters = Set("+0123456789 ()-/.")

    /// Only digits and phone punctuation, at least six digits, and not a date ("31.12.1990", "1990-12-31").
    private static func isPhoneShaped(_ text: String) -> Bool {
        guard text.allSatisfy(phoneCharacters.contains), text.filter(\.isNumber).count >= 6 else { return false }
        let groups = text.split { !$0.isNumber }
        let separators = Set(text.filter { !$0.isNumber })
        let isDate = groups.count == 3 && separators.count == 1 && separators.isSubset(of: ["/", ".", "-"])
            && groups.contains { $0.count == 4 } && groups.filter({ $0.count <= 2 }).count == 2
        return !isDate
    }

    // MARK: Tables

    /// Keys, written the way `SecureFieldDetector.normalizedWords` folds text: lower case, no accents, "ß" as "ss",
    /// camelCase and separators split ("E-Mail-Adresse" → e mail adresse).
    enum Tables {
        static let nameKinds: Set<FieldKind> = [.fullName, .firstName, .lastName]
        static let numberedPersonKinds: Set<FieldKind> = [.fullName, .firstName, .lastName, .email, .phone]
        static let otherPersonNumbers: Set<String> = ["2", "3", "4", "5", "6", "7", "8", "9"]
        static let streetNumberWords: Set<String> = ["number", "nummer", "nr", "no", "numero", "hausnummer"]
        static let conjunctions: Set<String> = ["and", "und", "et", "e", "y"]
        static let toWords: Set<String> = ["to", "an", "a", "para"]

        /// Words that say nothing about what is asked; a weak key ("Name") may stand with them ("Your name").
        /// "Customer" and "contact" are not among them: "Customer name" may well be someone else's.
        static let fillers: Set<String> = [
            "your", "you", "my", "the", "a", "an", "of", "please", "enter", "here", "required", "optional", "input",
            "field", "form", "txt", "text", "tb", "fld", "inp", "value", "ihr", "ihre", "dein", "deine", "bitte",
            "votre", "ton", "ta", "il", "la", "lo", "tuo", "tua", "suo", "sua", "su", "tu", "de", "der", "die", "das",
            "du", "des", "le", "les", "el", "del", "di", "da", "d", "l", "billing", "shipping", "delivery",
            "personal", "primary", "main", "home",
            // Polite placeholders: "Geben Sie hier Ihre E-Mail ein", "Veuillez entrer votre e-mail",
            // "Inserisci qui la tua email", "Ingrese aquí su correo por favor", "Type your email".
            "geben", "sie", "ein", "eine", "einen", "ihren", "ihrer", "hier", "eingeben", "angeben", "veuillez",
            "entrer", "entrez", "saisir", "saisissez", "indiquer", "indiquez", "renseigner", "renseignez", "ici",
            "inserisci", "inserire", "indica", "indicare", "qui", "per", "favore", "ingresa", "ingrese", "introduce",
            "introduzca", "escribe", "escriba", "aqui", "por", "favor", "type", "provide", "insert",
        ]
        /// Fillers that say the text is about the person filling in the form.
        static let personalWords: Set<String> = [
            "your", "you", "my", "ihr", "ihre", "dein", "deine", "votre", "ton", "ta", "tuo", "tua", "suo", "sua", "su",
            "tu",
        ]
        /// More words than this besides the keys and fillers make a sentence, not a label (strong keys in
        /// people-facing texts; weak keys have to stand alone anyway).
        static let maximumExtraWords = 2
        /// Words of form-control class names that say nothing ("wpcf7-validates-as-email", "form-control").
        static let classFillers: Set<String> = [
            "control", "ctrl", "wpcf7", "validates", "as", "js", "textbox", "textinput", "intl", "iti", "is",
        ]
        /// Class names with these are styling or layout ("hide-on-mobile", "grid-cell", "col-md-6").
        static let layoutWords: Set<String> = [
            "mobile", "mobil", "movil", "cell", "portable", "handy", "desktop", "tablet", "grid", "col", "row",
            "hide", "hidden", "show", "visible", "sm", "md", "lg", "xl", "xs", "editor", "editable",
        ]
        /// Writing, not a detail: descriptions, notes, comments, messages and questions, in five languages.
        static let proseWords: Set<String> = [
            "description", "describe", "notes", "note", "comment", "comments", "message", "messages", "tell", "why",
            "explain", "about", "feedback", "bio", "biography", "summary", "motivation", "question", "questions",
            "beschreibung", "beschreiben", "beschreibe", "notiz", "notizen", "bemerkung", "bemerkungen", "anmerkung",
            "anmerkungen", "kommentar", "kommentare", "nachricht", "warum", "erzahl", "erzahle", "erzahlen",
            "decrivez", "decrire", "decris", "remarque", "remarques", "commentaire", "commentaires", "pourquoi",
            "parlez", "expliquez", "descrizione", "descrivi", "descrivere", "nota", "commento", "commenti", "messaggio",
            "perche", "raccontaci", "spiega", "descripcion", "describa", "notas", "comentario", "comentarios",
            "mensaje", "porque", "cuentanos", "explica",
        ]
        /// Sites where a lone "Name" sits next to "Vorname" and means the surname.
        static let germanSpeakingDomains: [String] = ["de", "at", "ch", "li"]

        // MARK: Not mine

        static let notMineWords: Set<String> = [
            // Search
            "search", "suche", "suchen", "recherche", "rechercher", "cerca", "cercare", "buscar", "busqueda", "query",
            "filter", "filtern", "filtrer", "filtro",
            // Someone else
            "recipient", "recipients", "empfanger", "empfangers", "empfangerin", "destinataire", "destinataires",
            "destinatario", "destinatarios", "destinatari", "beneficiary", "beneficiaire", "begunstigter",
            "beneficiario", "friend", "friends", "freund", "freundin", "ami", "amie", "amico", "amica", "amigo", "amiga",
            "referral", "referrer", "referee", "reference", "referenz", "referenzperson", "emergency", "notfall",
            "notfallkontakt", "urgence", "emergenza", "emergencia", "spouse", "partner", "ehepartner", "conjoint",
            "coniuge", "conyuge", "child", "children", "kind", "kinder", "enfant", "figlio", "figlia", "hijo", "hija",
            "parent", "parents", "eltern", "mother", "father", "mutter", "vater", "guardian", "manager", "supervisor",
            "vorgesetzter", "ansprechpartner", "ansprechperson", "kontaktperson", "cc", "bcc", "other", "another",
            "additional", "alternative", "weitere", "zusatzliche", "autre", "altro", "otro", "gift", "geschenk",
            "cadeau", "regalo", "invite", "invitee", "guest", "guests", "attendee", "attendees", "participant",
            "participants", "colleague", "colleagues", "teammate", "teammates", "client", "clients", "kunde", "kunden",
            "kundin", "gast", "gaste", "teilnehmer", "teilnehmerin", "patient", "patients", "student", "students",
            "employee", "employees",
            // Payment and identity
            "card", "cards", "cardholder", "karte", "karteninhaber", "carte", "titulaire", "carta", "titolare",
            "tarjeta", "titular", "iban", "bic", "swift", "bank", "routing", "ssn", "ahv", "avs", "passport",
            "reisepass", "passeport", "passaporto", "pasaporte", "coupon", "voucher", "gutschein", "promo", "captcha",
        ]
        static let notMinePhrases: [[String]] = [
            ["contact", "person"], ["personne", "de", "contact"], ["persona", "di", "contatto"], ["persona", "de", "contacto"],
        ]
        /// Glued into ids ("recipientemail", "searchbox"). Only words that never hide inside harmless ones.
        static let notMineAffixes: [String] = [
            "recipient", "empfanger", "destinataire", "destinatario", "beneficiary", "friend", "referral", "emergency",
            "search",
        ]

        // MARK: Kinds

        static let strongWordList: [FieldKind: [String]] = [
            .email: ["email", "emails", "mail", "courriel", "correo", "emailaddress", "mailadresse", "emailadresse",
                     "mailaddress"],
            .phone: ["phone", "phones", "telephone", "tel", "telefon", "telefono", "telefonnummer", "phonenumber",
                     "mobile", "mobil", "mobilnummer", "mobiltelefon", "handy", "handynummer", "natel", "natelnummer",
                     "cell", "cellphone", "cellular", "portable", "cellulare", "movil", "celular", "whatsapp"],
            .website: ["website", "websites", "webseite", "homepage", "webpage", "websiteurl", "webadresse"],
            .postalCode: ["zip", "zipcode", "postcode", "postalcode", "postleitzahl", "plz", "npa", "cap", "codepostal"],
            .city: ["city", "town", "ort", "stadt", "wohnort", "ortschaft", "ville", "localite", "citta", "comune",
                    "ciudad", "localidad", "poblacion", "locality", "municipality", "gemeinde"],
            .country: ["country", "countryname", "land", "pays", "paese", "nazione", "pais"],
            .street: ["street", "strasse", "streetaddress", "addressline1", "rue", "calle"],
            .address: ["postanschrift"],
            .company: ["company", "companyname", "firma", "firmenname", "unternehmen", "organisation", "organization",
                       "org", "societe", "entreprise", "azienda", "societa", "ditta", "empresa", "compania", "employer",
                       "arbeitgeber"],
            .jobTitle: ["jobtitle", "job", "beruf", "berufsbezeichnung", "occupation", "profession", "professione",
                        "profesion", "cargo", "puesto", "ruolo", "qualifica", "mansione"],
            .firstName: ["firstname", "fname", "givenname", "forename", "vorname", "prenom"],
            .lastName: ["lastname", "lname", "surname", "familyname", "nachname", "familienname", "cognome",
                        "apellido", "apellidos"],
            .fullName: ["fullname", "yourname"],
        ]

        static let weakWordList: [FieldKind: [String]] = [
            .website: ["web"],
            .street: ["address", "adresse", "anschrift", "indirizzo", "direccion", "domicilio", "wohnadresse",
                      "privatadresse", "lieferadresse", "rechnungsadresse", "billingaddress", "shippingaddress"],
            .jobTitle: ["position", "funktion", "fonction", "poste", "role", "rolle"],
            .firstName: ["nome"],
            .lastName: ["nom"],
            .fullName: ["name", "nombre"],
        ]

        static let idOnlyWeakWords: [String: FieldKind] = ["url": .website]

        static let weakExtras: [FieldKind: Set<String>] = [
            .street: ["postal", "mailing", "street", "line1", "1", "private", "privat", "residential"],
        ]

        /// Several words in a row. All of them count as strong keys.
        static let phraseList: [FieldKind: [String]] = [
            .email: ["e mail", "posta elettronica", "correo electronico"],
            .phone: ["phone number"],
            .website: ["site web", "site internet", "sito web", "sito internet", "sitio web", "pagina web",
                       "web address", "web adresse", "web url", "web site", "home page"],
            .postalCode: ["postal code", "post code", "code postal", "codice postale", "codigo postal"],
            .city: ["address level2"],
            .street: ["address line1", "address line 1", "address 1", "street address"],
            .address: ["full address", "complete address", "vollstandige adresse", "adresse complete",
                       "indirizzo completo", "direccion completa"],
            .company: ["raison sociale", "ragione sociale", "razon social"],
            .jobTitle: ["job title", "organization title", "titre du poste", "intitule du poste"],
            .firstName: ["first name", "given name"],
            .lastName: ["last name", "family name", "nom de famille"],
            .fullName: ["full name", "vollstandiger name", "nom complet", "nome completo", "nombre completo",
                        "nome e cognome", "nombre y apellidos", "vor und nachname", "first and last name",
                        "prenom et nom", "nom et prenom", "name and surname"],
        ]

        static let disqualifierList: [FieldKind: Set<String>] = [
            .email: ["subject", "betreff", "objet", "oggetto", "asunto", "message", "nachricht", "body", "signature",
                     "template", "server", "host", "hostname", "smtp", "imap", "pop", "pop3", "incoming", "outgoing",
                     "posteingang", "postausgang", "posteingangsserver", "postausgangsserver", "serveur", "entrant",
                     "sortant", "servidor", "entrante", "saliente", "port"],
            .phone: ["fax", "ext", "extension", "durchwahl", "code", "prefix", "vorwahl", "indicatif", "prefisso",
                     "prefijo", "country", "type", "verification"],
            .website: ["linkedin", "twitter", "github", "facebook", "instagram", "xing", "youtube", "tiktok", "social",
                       "profile", "image", "video", "callback", "redirect", "webhook", "feed", "rss", "api"],
            .city: ["birth", "geburtsort", "naissance", "nascita", "nacimiento", "departure", "arrival", "origin",
                    "destination", "abfahrt", "ankunft", "ziel", "depart", "arrivee", "partenza", "arrivo", "origen",
                    "destino"],
            .country: ["code", "dial", "prefix", "vorwahl", "indicatif", "prefisso", "prefijo", "birth",
                       "geburtsland", "naissance", "nascita", "nacimiento", "citizenship", "nationality", "issuing",
                       "issue", "ausstellungsland", "destination", "origin"],
            .street: ["2", "3", "line2", "line3", "address2", "addressline2", "zusatz", "adresszusatz", "complement",
                      "complemento", "apartment", "apt", "suite", "unit", "floor", "etage", "ip", "mac", "wallet",
                      "bitcoin", "btc", "ethereum", "crypto", "server", "host", "hostname"],
            .company: ["size", "grosse", "taille", "dimensione", "tamano", "type", "typ", "industry", "branche",
                       "sector", "settore", "employees", "mitarbeitende", "mitarbeiter", "id", "number", "nummer",
                       "nr", "uid", "vat", "mwst", "tva", "iva", "registration", "handelsregister", "revenue", "umsatz",
                       "founded", "logo", "domain"],
            .jobTitle: ["description", "beschreibung", "start", "end", "date", "datum", "level", "category",
                        "kategorie", "salary", "gehalt", "id"],
        ]

        /// Usernames, handles and accounts are not the user's name.
        static let nameDisqualifiers: Set<String> = [
            "user", "username", "login", "benutzer", "benutzername", "utilisateur", "utente", "usuario", "nickname",
            "pseudo", "alias", "display", "screen", "handle", "account",
        ]

        static func disqualifiers(for kind: FieldKind) -> Set<String> {
            nameKinds.contains(kind) ? nameDisqualifiers : disqualifierList[kind] ?? []
        }

        static let strongWords: [String: FieldKind] = index(strongWordList)
        static let weakWords: [String: FieldKind] = index(weakWordList)

        /// Longest first, so "first and last name" is taken before "last name".
        static let phrases: [(words: [String], kind: FieldKind)] = {
            var list: [(words: [String], kind: FieldKind)] = []
            for (kind, phrases) in phraseList {
                for phrase in phrases {
                    list.append((words: phrase.split(separator: " ").map(String.init), kind: kind))
                }
            }
            list.sort { first, second in
                if first.words.count != second.words.count { return first.words.count > second.words.count }
                return first.words.joined(separator: " ") < second.words.joined(separator: " ")
            }
            return list
        }()

        /// Single-word keys of five letters or more, for glued ids.
        static let affixKeys: [(key: String, kind: FieldKind, isStrong: Bool)] = {
            var keys: [(key: String, kind: FieldKind, isStrong: Bool)] = []
            for (kind, words) in strongWordList {
                for word in words where word.count >= 5 { keys.append((key: word, kind: kind, isStrong: true)) }
            }
            for (kind, words) in weakWordList {
                for word in words where word.count >= 5 { keys.append((key: word, kind: kind, isStrong: false)) }
            }
            keys.sort { first, second in
                first.key.count != second.key.count ? first.key.count > second.key.count : first.key < second.key
            }
            return keys
        }()

        private static func index(_ list: [FieldKind: [String]]) -> [String: FieldKind] {
            var result: [String: FieldKind] = [:]
            for (kind, words) in list {
                for word in words { result[word] = kind }
            }
            return result
        }
    }
}
