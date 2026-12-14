import Foundation

/// Turns token pieces (raw bytes) into text. A piece can end in the middle of a multi-byte UTF-8 character
/// (emoji, CJK, accented letters split into byte tokens); those bytes wait for the next piece.
struct UTF8StreamDecoder {
    private var pending: [UInt8] = []

    mutating func decode(_ bytes: some Sequence<UInt8>) -> String {
        pending.append(contentsOf: bytes)
        let complete = Self.completePrefixLength(of: pending)
        let text = String(decoding: pending[..<complete], as: UTF8.self)
        pending.removeFirst(complete)
        return text
    }

    /// Length of the longest prefix that does not end inside an unfinished UTF-8 sequence.
    static func completePrefixLength(of bytes: [UInt8]) -> Int {
        var index = bytes.count - 1
        while index >= 0, bytes.count - index <= 4 {
            let byte = bytes[index]
            if byte & 0b1100_0000 != 0b1000_0000 {
                let needed: Int
                switch byte {
                case 0xF0...: needed = 4
                case 0xE0...: needed = 3
                case 0xC0...: needed = 2
                default: needed = 1
                }
                return bytes.count - index < needed ? index : bytes.count
            }
            index -= 1
        }
        return bytes.count
    }
}

/// Token healing: generation must reproduce `text` before it may continue freely.
/// Works on bytes because token pieces are bytes, not characters.
struct HealingConstraint {
    private(set) var remaining: [UInt8]

    init(_ text: String) {
        remaining = Array(text.utf8)
    }

    var isSatisfied: Bool { remaining.isEmpty }

    /// A piece is allowed when it agrees with the remaining bytes for as long as both last:
    /// `" mo"` allows `" move"`, `" m"` and `" mo"`, but not `" ma"` or an empty piece.
    func allows(_ piece: UnsafeBufferPointer<UInt8>) -> Bool {
        guard !piece.isEmpty else { return false }
        let count = min(piece.count, remaining.count)
        for index in 0..<count where piece[index] != remaining[index] {
            return false
        }
        return true
    }

    mutating func consume(_ piece: some Collection<UInt8>) {
        remaining.removeFirst(min(piece.count, remaining.count))
    }
}

/// KV-cache bookkeeping that does not need a model.
enum TokenWindow {
    /// How many leading tokens of `new` are already in the cache. At least one token is always left to
    /// decode, because the logits of the last prompt token are needed to sample the next one.
    static func reusableCount(cached: [Int32], new: [Int32]) -> Int {
        var count = 0
        let limit = min(cached.count, new.count - 1)
        while count < limit, cached[count] == new[count] { count += 1 }
        return max(count, 0)
    }

    /// Fits a prompt into `limit` tokens by keeping the first `keepingFirst` tokens (BOS) and the most recent rest.
    static func fit(_ tokens: [Int32], limit: Int, keepingFirst: Int) -> [Int32] {
        guard tokens.count > limit else { return tokens }
        let head = min(keepingFirst, limit)
        return Array(tokens.prefix(head)) + Array(tokens.suffix(limit - head))
    }
}
