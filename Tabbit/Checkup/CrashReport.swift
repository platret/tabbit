import Foundation

/// Tabbit's own last crash, for the "Not working here?" report. macOS writes a crash report to a folder in the user's
/// Library; Tabbit only looks there when the user asks for the check, and only takes the date, the version, the kind of
/// crash and where in the code it happened. The messages in it are left out, as they can quote text.
struct CrashReport: Equatable {
    static let maxAgeDays = 14
    /// Most steps of the call stack kept.
    static let maxFrames = 5

    var day: String
    var version: String
    /// e.g. "EXC_BAD_ACCESS SIGSEGV".
    var kind: String
    /// From the innermost call outwards, e.g. "libsystem_kernel.dylib+9 < Tabbit+48213".
    var place: String

    var summary: String { "\(day), \(version), \(kind)" }

    static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    }

    static func latest(in folder: URL = defaultFolder, now: Date = Date()) -> CrashReport? {
        let oldest = now.addingTimeInterval(-Double(maxAgeDays) * 86_400)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("\(Brand.name)-") && $0.pathExtension == "ips" }
            .compactMap { file in
                (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (file, $0) }
            }
            .filter { $0.1 >= oldest }
            .sorted { $0.1 > $1.1 }
            .lazy
            .compactMap { (try? Data(contentsOf: $0.0)).flatMap(parse) }
            .first
    }

    /// An `.ips` file: one line of JSON about the report, then the report itself as JSON.
    static func parse(_ data: Data) -> CrashReport? {
        guard let lineEnd = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = try? JSONSerialization.jsonObject(with: data[..<lineEnd]) as? [String: Any],
              let report = try? JSONSerialization.jsonObject(with: data[data.index(after: lineEnd)...]) as? [String: Any],
              header["bundleID"] as? String == Bundle.main.bundleIdentifier,
              let exception = report["exception"] as? [String: Any]
        else { return nil }
        let kind = [exception["type"], exception["signal"]].compactMap { word($0) }.joined(separator: " ")
        let version = [header["app_version"], header["build_version"]].compactMap { word($0) }.joined(separator: " ")
        return CrashReport(
            day: (header["timestamp"] as? String).map { String($0.prefix(10)) }.flatMap { word($0) } ?? "unknown day",
            version: version.isEmpty ? "unknown version" : version,
            kind: kind.isEmpty ? "unknown kind" : kind,
            place: place(in: report))
    }

    private static func place(in report: [String: Any]) -> String {
        let threads = report["threads"] as? [[String: Any]] ?? []
        let images = report["usedImages"] as? [[String: Any]] ?? []
        let crashed = threads.first { $0["triggered"] as? Bool == true }
        let frames = (crashed?["frames"] as? [[String: Any]] ?? []).compactMap { frame -> String? in
            guard let index = frame["imageIndex"] as? Int, images.indices.contains(index),
                  let name = word(images[index]["name"]), let offset = frame["imageOffset"] as? Int else { return nil }
            return "\(name)+\(offset)"
        }
        // What macOS does after the crash says little: the first step in Tabbit's own code is the one to see.
        let own = frames.firstIndex { $0.hasPrefix("\(Brand.name)") } ?? 0
        let kept = frames.dropFirst(max(0, own - 1)).prefix(maxFrames)
        return kept.isEmpty ? "unknown" : kept.joined(separator: " < ")
    }

    /// Names and numbers only, no sentences.
    private static func word(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= 60,
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-+".contains($0)) }) else { return nil }
        return text
    }
}
