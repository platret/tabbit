import Foundation
import Observation
import os

/// The language of Tabbit's own menus, settings and welcome tour. English unless the user picks another one, whatever
/// language the Mac is set to. Not the language they write in (`WritingLanguage`).
enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case english = "en", german = "de", french = "fr", italian = "it", spanish = "es"

    var id: String { rawValue }

    /// The language's own name, as the pickers show it.
    var nativeName: String {
        switch self {
        case .english: return "English"
        case .german: return "Deutsch"
        case .french: return "Français"
        case .italian: return "Italiano"
        case .spanish: return "Español"
        }
    }

    /// For month names and times, with the Mac's own region. nil for English, which follows the Mac as it always did.
    var locale: Locale? {
        guard self != .english else { return nil }
        guard let region = Locale.current.region?.identifier else { return Locale(identifier: rawValue) }
        return Locale(identifier: "\(rawValue)_\(region)")
    }
}

/// A text of the app, written in English where it is used. The values in it are kept apart, so the English sentence with
/// "%@" in their places is the key of its translation. The app's name stays part of the sentence.
struct AppText: ExpressibleByStringInterpolation {
    private(set) var key: String
    private(set) var values: [String]

    init(stringLiteral value: String) {
        key = value
        values = []
    }

    init(key: String, values: [String] = []) {
        self.key = key
        self.values = values
    }

    init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }

    struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var key = ""
        fileprivate var values: [String] = []

        init(literalCapacity: Int, interpolationCount: Int) {}

        mutating func appendLiteral(_ literal: String) { key += literal }

        mutating func appendInterpolation<Value>(_ value: Value) {
            let text = String(describing: value)
            guard text != Brand.name else { return key += text }
            key += "%@"
            values.append(text)
        }
    }

    static func + (first: AppText, second: AppText) -> AppText {
        AppText(key: first.key + second.key, values: first.values + second.values)
    }

    /// `template` with the values in place of "%@", in order, or of "%1$@", "%2$@" where a language needs another order.
    func filled(_ template: String) -> String {
        guard !values.isEmpty else { return template }
        var next = 0
        return template.replacing(/%(?:(\d)\$)?@/) { match in
            let index = match.1.flatMap { Int($0) }.map { $0 - 1 } ?? next
            next += 1
            return values.indices.contains(index) ? values[index] : ""
        }
    }
}

/// The app's texts in the language the user picked. Views that show one are drawn again when it changes.
final class AppTexts: Observable, @unchecked Sendable {
    static let shared = AppTexts(language: UserDefaults.standard.string(forKey: languageKey).flatMap(AppLanguage.init) ?? .english)
    static let languageKey = "appLanguage"

    private struct State {
        var language: AppLanguage
        var translations: [String: String]
    }

    private let registrar = ObservationRegistrar()
    private let state: OSAllocatedUnfairLock<State>

    init(language: AppLanguage) {
        state = OSAllocatedUnfairLock(initialState: State(language: language, translations: Self.translations(for: language)))
    }

    var language: AppLanguage {
        get {
            registrar.access(self, keyPath: \.language)
            return state.withLock { $0.language }
        }
        set {
            let translations = Self.translations(for: newValue)
            registrar.withMutation(of: self, keyPath: \.language) {
                state.withLock { $0 = State(language: newValue, translations: translations) }
            }
        }
    }

    /// For dates in the app's language.
    var locale: Locale { language.locale ?? .autoupdatingCurrent }

    func text(_ text: AppText) -> String {
        registrar.access(self, keyPath: \.language)
        return text.filled(state.withLock { $0.translations[text.key] } ?? text.key)
    }

    /// English sentence to translation. Empty for English.
    static func translations(for language: AppLanguage, in bundle: Bundle = .main) -> [String: String] {
        guard language != .english, let url = bundle.url(forResource: language.rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}

/// `text` in the app's language. English where a translation is missing.
func tr(_ text: AppText) -> String { AppTexts.shared.text(text) }

/// One text for 1 and another one for every other number.
func tr(_ count: Int, one: AppText, other: AppText) -> String { tr(count == 1 ? one : other) }
