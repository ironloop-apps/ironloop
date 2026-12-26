import Foundation

/// The search over a short list on the device.
enum TextFind {
    /// Every word you typed is somewhere in it. Capitals, accents and the gaps in a number don't matter:
    /// "x0000" finds "X 00-00".
    static func matches(_ query: String, in texts: [String]) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func has(_ word: String) -> Bool {
            let close = tight(word)
            return texts.contains { $0.range(of: word, options: options) != nil || (!close.isEmpty && close.contains(where: \.isNumber) && tight($0).range(of: close, options: options) != nil) }
        }
        return words.allSatisfy(has)
            // A card number typed in fours, saved in one piece.
            || (words.allSatisfy { $0.allSatisfy(\.isNumber) } && has(words.joined()))
    }

    private static func tight(_ s: String) -> String { s.filter { $0.isLetter || $0.isNumber } }
}
