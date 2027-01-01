/// Numbers as people type them.
public enum Typed {
    /// The same text with its digits as 0 to 9 and "." for the decimals: the number pad of an iPhone in Arabic, for
    /// one, has digits and a decimal sign of its own, and half of Europe types a comma.
    public static func number(_ text: String) -> String {
        String(text.map { c -> Character in
            if let n = c.wholeNumberValue, (0...9).contains(n) { return Character(String(n)) }
            return c == "," || c == "\u{066B}" ? "." : c
        })
    }

    /// Only the digits of it, `most` at most: for a count.
    public static func count(_ text: String, most: Int) -> String {
        String(number(text).filter { $0.isASCII && $0.isNumber }.prefix(most))
    }
}
