import Foundation

/// A detail the user enters on Settings › About me. The name is not one: it is `Preferences.userName`.
enum AboutMeDetail: String, CaseIterable, Codable, Sendable {
    case email, phone, website, street, postalCode, city, country, company, jobTitle

    /// Longest stored value in characters.
    var maxLength: Int {
        switch self {
        case .email, .website: return 100
        case .phone: return 30
        case .street, .company: return 80
        case .postalCode: return 12
        case .city, .country: return 50
        case .jobTitle: return 60
        }
    }

    /// Email and website lose every space, not only the outer ones.
    var removesSpaces: Bool { self == .email || self == .website }
}

/// Pure helpers for storing details (like `UserName`).
enum AboutMe {
    /// Spaces removed (email, website) or collapsed and trimmed (everything else, newlines too), then capped like
    /// `UserName.normalized` at `detail.maxLength` characters and `3 * detail.maxLength` code points.
    static func normalized(_ raw: String, as detail: AboutMeDetail) -> String {
        let text = detail.removesSpaces ? String(raw.filter { !$0.isWhitespace }) : raw
        return UserName.normalized(text, maxLength: detail.maxLength, maxScalars: 3 * detail.maxLength)
    }

    /// A stored dictionary made safe: unknown keys and empty values dropped, every value normalized.
    static func normalized(_ stored: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in stored {
            guard let detail = AboutMeDetail(rawValue: key) else { continue }
            let clean = Self.normalized(value, as: detail)
            if !clean.isEmpty { result[key] = clean }
        }
        return result
    }
}

/// What a form field asks for, or which detail a free-text cue wants.
enum FieldKind: String, CaseIterable, Sendable {
    case fullName, firstName, lastName, email, phone, website, street, postalCode, city, country, company, jobTitle
    /// Street, postal code and city on one line: "Full address" fields and "my address is".
    case address
}

/// The user's details for one request, as the engine uses them. Empty while About me is switched off, so every
/// caller gets the switched-off behaviour for free.
struct AboutMeFacts: Equatable {
    var name: String
    var details: [AboutMeDetail: String]

    init(name: String = "", details: [AboutMeDetail: String] = [:]) {
        self.name = name
        self.details = details.filter { !$0.value.isEmpty }
    }

    /// Reads Preferences; empty when `aboutMeEnabled` is false.
    @MainActor init(preferences: Preferences) {
        guard preferences.aboutMeEnabled else {
            self.init()
            return
        }
        var details: [AboutMeDetail: String] = [:]
        for detail in AboutMeDetail.allCases {
            let value = preferences.aboutMe(detail)
            if !value.isEmpty { details[detail] = value }
        }
        self.init(name: preferences.userName, details: details)
    }

    /// A name or any detail is set.
    var hasAny: Bool { !name.isEmpty || !details.isEmpty }

    /// The text for a kind, or nil when it is empty or cannot be told.
    func value(for kind: FieldKind) -> String? {
        let value: String?
        switch kind {
        case .fullName: value = name
        case .firstName: value = name.isEmpty ? nil : UserName.firstName(of: name)
        case .lastName: value = lastName
        case .address: value = address
        case .email: value = details[.email]
        case .phone: value = details[.phone]
        case .website: value = details[.website]
        case .street: value = details[.street]
        case .postalCode: value = details[.postalCode]
        case .city: value = details[.city]
        case .country: value = details[.country]
        case .company: value = details[.company]
        case .jobTitle: value = details[.jobTitle]
        }
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    /// Every non-empty detail, never the name: the junk rules leave these alone (`CompletionRequest.ownFacts`).
    var guardExemptions: [String] {
        AboutMeDetail.allCases.compactMap { details[$0] }.filter { !$0.isEmpty }
    }

    /// Lower-cased words of the name, so typing one's own name in prose never pulls up the email.
    var nameWords: Set<String> {
        Set(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() })
    }

    /// Exactly two words without titles: the second. One word says nothing; with three or more, middle names and
    /// particles ("van der", "de la") make it a guess.
    private var lastName: String? {
        let words = name.split(separator: " ").filter { !UserName.isTitle($0) }
        guard words.count == 2 else { return nil }
        return String(words[1])
    }

    /// "Bahnhofstrasse 12, 8001 Zürich": needs a street; the country is left out.
    private var address: String? {
        guard let street = details[.street], !street.isEmpty else { return nil }
        let place = [details[.postalCode], details[.city]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return place.isEmpty ? street : street + ", " + place
    }
}
