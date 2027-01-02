import Foundation

/// Every setting the sidebar search can find, with the page it lives on.
struct SettingsSearchEntry: Identifiable, Hashable {
    var title: String
    var page: SettingsPage
    /// Extra words people might type for this setting.
    var keywords: [String] = []

    /// The line under the title in the results.
    var subtitle: String { page.title }

    var id: String { "\(page.rawValue).\(title)" }
}

enum SettingsSearchIndex {
    /// In the app's language. The English title stays a keyword, for people who know a setting by that name.
    static var entries: [SettingsSearchEntry] {
        guard AppTexts.shared.language != .english else { return englishEntries }
        return englishEntries.map {
            SettingsSearchEntry(title: tr(AppText(key: $0.title)), page: $0.page, keywords: $0.keywords + [$0.title])
        }
    }

    private static let englishEntries: [SettingsSearchEntry] = [
        .init(title: "Suggestions active", page: .general, keywords: ["enable", "disable", "on", "off", "ghost", "autocomplete"]),
        .init(title: "Open \(Brand.name) at login", page: .general, keywords: ["startup", "launch", "login items", "boot"]),
        .init(title: "Show \(Brand.name) in the Dock", page: .general, keywords: ["dock", "icon", "menu bar", "hide", "app switcher"]),
        .init(title: "Play sounds", page: .general, keywords: ["sound", "audio", "chime", "effects", "mute", "quiet", "volume"]),
        .init(title: "Words accepted today", page: .general, keywords: ["today", "count"]),
        .init(title: "Suggestion length", page: .general, keywords: ["words", "long", "short", "max"]),
        .init(title: "Trigger delay", page: .general, keywords: ["delay", "milliseconds", "ms", "speed", "debounce"]),
        .init(title: "Save battery", page: .general, keywords: ["low power", "energy", "power", "laptop", "macbook", "charge", "heat", "fan"]),
        .init(title: "Suggestion style", page: .general, keywords: ["bubble", "pill", "inline", "ghost", "floating", "look", "appearance"]),
        .init(title: "Use what's on screen", page: .general, keywords: ["screen", "context", "ocr", "screen recording"]),
        .init(title: "Use the web page", page: .general, keywords: ["browser", "page", "context", "website"]),
        .init(title: "Use recent clipboard text", page: .general, keywords: ["copy", "copied", "paste", "pasteboard", "context"]),
        .init(title: "Fix typos", page: .general, keywords: ["spelling", "typo", "correct", "autocorrect", "double", "doubled", "repeated"]),
        .init(title: "Suggest emoji", page: .general, keywords: ["emoji", "smiley", "emoticon"]),
        .init(title: "Quick maths", page: .general, keywords: ["math", "calculator", "calculate", "percent", "units", "convert", "conversion", "numbers"]),
        .init(title: "Turn off macOS’s own grey suggestions", page: .general, keywords: ["inline", "predictive", "predictions", "prediction", "apple", "ghost", "gray", "conflict", "keyboard"]),
        .init(title: "Swiss spelling", page: .general, keywords: ["language", "languages", "german", "deutsch", "swiss", "switzerland", "ss", "eszett", "spelling"]),
        .init(title: "British spelling", page: .general, keywords: ["language", "english", "british", "uk", "american", "australian", "colour", "color", "spelling"]),
        .init(title: "App language", page: .general, keywords: ["language", "german", "french", "italian", "spanish", "english", "deutsch", "sprache", "langue", "lingua", "idioma", "translation", "interface"]),
        .init(title: "Languages", page: .general, keywords: ["language", "german", "french", "italian", "spanish", "deutsch", "français", "detect"]),
        .init(title: "Learned words", page: .general, keywords: ["vocabulary", "names", "acronyms", "dictionary", "phrases"]),
        .init(title: "Learn my phrases", page: .general, keywords: ["phrases", "sentences", "learn", "personal", "habits", "vocabulary", "learned phrases"]),
        .init(title: "Add a word or phrase", page: .general, keywords: ["add", "custom", "dictionary", "word", "phrase", "names", "vocabulary", "own"]),
        .init(title: "Settings file", page: .general, keywords: ["export", "import", "backup", "back up", "save", "load", "restore", "transfer", "move", "new mac"]),
        .init(title: "Name", page: .aboutMe, keywords: ["your name", "personal", "sign-off", "signature", "greeting", "me", "first name", "last name"]),
        .init(title: "Suggest my details", page: .aboutMe, keywords: ["about me", "autofill", "fill", "form", "forms", "personal", "details", "on", "off"]),
        .init(title: "Email", page: .aboutMe, keywords: ["e-mail", "mail", "address", "contact", "personal"]),
        .init(title: "Phone", page: .aboutMe, keywords: ["number", "mobile", "telephone", "telefon", "natel", "handy", "cell", "contact"]),
        .init(title: "Website", page: .aboutMe, keywords: ["url", "homepage", "site", "web", "link"]),
        .init(title: "Address", page: .aboutMe, keywords: ["street", "postal code", "zip", "postcode", "plz", "npa", "city", "town", "country", "home"]),
        .init(title: "Company", page: .aboutMe, keywords: ["work", "job title", "employer", "firma", "organization", "position", "business"]),
        .init(title: "Statistics", page: .statistics, keywords: ["stats", "words", "saved", "time", "chart", "history"]),
        .init(title: "Writing style", page: .style, keywords: ["tone", "casual", "professional", "short", "formal", "friendly", "per app", "style"]),
        .init(title: "Your instructions", page: .style, keywords: ["custom", "instruction", "prompt", "note", "about me", "personal", "per app"]),
        .init(title: "Style per app", page: .style, keywords: ["app", "tone", "mail", "slack", "messages", "whatsapp", "teams", "outlook"]),
        .init(title: "Style per website", page: .style, keywords: ["site", "web", "browser", "tone", "gmail", "linkedin", "domain", "host"]),
        .init(title: "Rewrite presets", page: .rewrite, keywords: ["preset", "custom", "prompt", "instruction", "tone", "professional", "casual", "translate", "order", "hide", "number", "rename"]),
        .init(title: "Preset shortcuts", page: .rewrite, keywords: ["shortcut", "hotkey", "key", "headless", "background", "without panel", "rewrite", "tone"]),
        .init(title: "Add a preset", page: .rewrite, keywords: ["new", "custom", "prompt", "instruction", "own", "tone"]),
        .init(title: "Suggestion model", page: .models, keywords: ["provider", "backend", "select", "choose", "llama", "gguf", "apple intelligence", "ollama", "lm studio", "server"]),
        .init(title: "Rewrite model", page: .models, keywords: ["translate", "second model", "separate", "quality", "memory", "llama", "ollama"]),
        .init(title: "Ollama", page: .models, keywords: ["provider", "server", "local", "own model", "backend", "port", "11434"]),
        .init(title: "LM Studio", page: .models, keywords: ["provider", "server", "local", "own model", "backend", "port", "1234", "lmstudio"]),
        .init(title: "Server address", page: .models, keywords: ["ollama", "lm studio", "localhost", "port", "url", "host", "127.0.0.1"]),
        .init(title: "Check connection", page: .models, keywords: ["ollama", "lm studio", "server", "connect", "running", "test"]),
        .init(title: "Server model", page: .models, keywords: ["ollama", "lm studio", "model", "pick", "choose", "list"]),
        .init(title: "Models", page: .models, keywords: ["gemma", "qwen", "llama", "download", "model file"]),
        .init(title: "Open models folder", page: .models, keywords: ["folder", "gguf", "refresh", "file"]),
        .init(title: "Accessibility", page: .permissions, keywords: ["permission", "privacy", "grant"]),
        .init(title: "Input Monitoring", page: .permissions, keywords: ["permission", "keyboard", "privacy", "grant"]),
        .init(title: "Screen Recording", page: .permissions, keywords: ["permission", "screen", "privacy", "grant"]),
        .init(title: "Reset permissions", page: .permissions, keywords: ["tcc", "reset", "privacy"]),
        .init(title: "Accept next word", page: .keyboard, keywords: ["tab", "key", "shortcut", "accept"]),
        .init(title: "Accept full completion", page: .keyboard, keywords: ["backtick", "grave", "key", "shortcut", "accept"]),
        .init(title: "Accept with arrow keys", page: .keyboard, keywords: ["arrow", "right", "option", "sentence", "word", "accept", "key"]),
        .init(title: "Numbered word choices", page: .keyboard, keywords: ["alternatives", "list", "number", "control", "next word", "pick", "options"]),
        .init(title: "Synonyms for a selected word", page: .keyboard, keywords: ["synonym", "thesaurus", "alternatives", "other word", "selection", "number", "control"]),
        .init(title: "Toggle suggestions everywhere", page: .keyboard, keywords: ["shortcut", "hotkey", "global", "on", "off"]),
        .init(title: "Toggle suggestions in the current app", page: .keyboard, keywords: ["shortcut", "hotkey", "app"]),
        .init(title: "Rewrite selected text", page: .keyboard, keywords: ["rewrite", "tone", "shortcut", "option", "translate", "translation", "language"]),
        .init(title: "Blocked apps", page: .blocklist, keywords: ["block", "exclude", "terminal", "app", "ignore"]),
        .init(title: "Only in these apps", page: .blocklist, keywords: ["allow", "allowlist", "whitelist", "choose", "chosen", "only", "app"]),
        .init(title: "Blocked websites", page: .blocklist, keywords: ["block", "site", "domain", "host", "url"]),
        .init(title: "Text shortcuts", page: .shortcuts, keywords: ["shortcut", "snippet", "expand", "expansion", "abbreviation", "trigger", "address", "template", "text replacement"]),
        .init(title: "Add a shortcut", page: .shortcuts, keywords: ["new", "snippet", "trigger", ";"]),
        .init(title: "Star on GitHub", page: .support, keywords: ["github", "star", "support", "free"]),
        .init(title: "Report a bug", page: .support, keywords: ["issue", "bug", "feedback", "problem"]),
        .init(title: "Not working here?", page: .support, keywords: ["report", "diagnostic", "check", "compatibility", "app", "broken", "help", "github"]),
        .init(title: "Version", page: .about, keywords: ["build", "version"]),
        .init(title: "Check for updates", page: .about, keywords: ["update", "updates", "version", "upgrade", "new version", "sparkle"]),
        .init(title: "Check for updates on startup", page: .about, keywords: ["update", "updates", "version", "upgrade", "automatic", "launch", "start"]),
        .init(title: "Website", page: .about, keywords: ["site", "homepage"]),
        .init(title: "Welcome tour", page: .about, keywords: ["welcome", "tour", "onboarding", "tutorial", "setup", "intro"]),
        .init(title: "Credits", page: .about, keywords: ["licence", "license", "open source", "llama.cpp", "sparkle"]),
        .init(title: "Your month with \(Brand.name)", page: .statistics, keywords: ["share", "time saved", "month", "monthly", "image", "card", "recap", "words"]),
    ]

    /// Entries matching every word of the query: each word must start a word of the title, page name or keywords.
    /// Title matches come first.
    static func search(_ query: String, in entries: [SettingsSearchEntry] = entries) -> [SettingsSearchEntry] {
        let terms = words(in: query)
        guard !terms.isEmpty else { return [] }

        let scored: [(entry: SettingsSearchEntry, titleHit: Bool)] = entries.compactMap { entry in
            let titleWords = words(in: entry.title)
            let allWords = titleWords + words(in: entry.page.title) + entry.keywords.flatMap(words(in:))
            guard terms.allSatisfy({ term in allWords.contains { $0.hasPrefix(term) } }) else { return nil }
            let titleHit = terms.allSatisfy { term in titleWords.contains { $0.hasPrefix(term) } }
            return (entry, titleHit)
        }
        return scored.filter(\.titleHit).map(\.entry) + scored.filter { !$0.titleHit }.map(\.entry)
    }

    /// Letters, digits, "." (llama.cpp) and ";" (a shortcut's trigger mark, so ";" finds the Shortcuts page).
    private static func words(in text: String) -> [String] {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".;")).inverted)
            .filter { !$0.isEmpty }
    }
}
