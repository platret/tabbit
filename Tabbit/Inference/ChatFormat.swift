import Foundation

/// Chat formats that llama.cpp's built-in template list does not cover yet, recognised by their markers.
enum ChatFormat {
    /// The prompt for a system + user exchange, ending where the model's reply starts.
    /// The beginning-of-sequence token is not included; the tokenizer adds it.
    static func format(template: String, system: String, user: String) -> String? {
        if template.contains("<|turn>") {
            return gemma4(system: system, user: user)
        }
        return nil
    }

    private static func gemma4(system: String, user: String) -> String {
        let system = system.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        var prompt = ""
        if !system.isEmpty {
            prompt += "<|turn>system\n\(system)<turn|>\n"
        }
        prompt += "<|turn>user\n\(user)<turn|>\n<|turn>model\n"
        return prompt
    }
}
