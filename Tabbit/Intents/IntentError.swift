import AppIntents
import Foundation

/// Why a Shortcuts action could not do its job. The message is what Shortcuts and Siri show,
/// so it says what happened and what to do about it in one or two short sentences.
enum TabbitIntentError: Error, Equatable, LocalizedError, CustomLocalizedStringResourceConvertible {
    /// No model is ready. Carries the loader's own explanation when there is one.
    case noModel(String?)
    /// The model is still loading after waiting for it.
    case modelStillLoading
    /// `translating`: the Translate action, so the message talks about translating rather than rewriting.
    case emptyText(translating: Bool)
    case textTooLong(limit: Int, translating: Bool)
    /// "Custom instruction" was picked as the tone but no instruction was given.
    case emptyInstruction
    /// The model answered with nothing usable.
    case emptyResult(translating: Bool)
    case appNotFound(String)
    case ambiguousApp(query: String, matches: [String])
    /// Tabbit never suggests inside itself, so it cannot be switched on or off there.
    case cannotTargetTabbit
    case missingApp

    var message: String {
        switch self {
        case .noModel(let reason?):
            return "\(Brand.name) has no model ready. \(reason)"
        case .noModel(nil):
            return "\(Brand.name) has no model ready. Pick one in Settings › Models."
        case .modelStillLoading:
            return "\(Brand.name)’s model is still loading. Try again in a moment."
        case .emptyText(let translating):
            return "There is no text to \(RewriteInstruction.verb(translating: translating))."
        case .textTooLong(let limit, let translating):
            return "That text is too long to \(RewriteInstruction.verb(translating: translating)). "
                + "Keep it under \(StatsFormat.number(limit)) characters."
        case .emptyInstruction:
            return "Add an instruction, or pick a tone other than Custom instruction."
        case .emptyResult(let translating):
            return RewriteInstruction.emptyResultMessage(translating: translating)
        case .appNotFound(let query):
            return "No app called “\(query)” is open. Open it first, or use its bundle ID (like com.apple.mail)."
        case .ambiguousApp(let query, let matches):
            return "“\(query)” matches several apps: \(matches.joined(separator: ", ")). Use the full name."
        case .cannotTargetTabbit:
            return "\(Brand.name) never suggests inside itself, so there is nothing to switch."
        case .missingApp:
            return "Pick an app."
        }
    }

    var errorDescription: String? { message }

    var localizedStringResource: LocalizedStringResource { "\(message)" }
}
