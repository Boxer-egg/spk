import Foundation

/// Strips filler words from a transcript with plain regexes. Deterministic and
/// on device, so it costs nothing and runs before any model-based refinement.
///
/// Chinese has no word boundaries, so its interjections are only removed at the
/// start of a clause — "他嗯了一声" keeps its 嗯, "嗯，我们开始" doesn't.
enum FillerRemoval {
    static let englishWords = [
        "uhhh", "uhh", "uhm", "umm", "mmm", "hmm", "ehh", "uh", "um", "hm", "mm", "mh",
    ]

    static let chineseWords = ["嗯", "呃", "额", "唔"]

    static func strip(_ text: String) -> String {
        let before = text
        var out = text

        let englishAlternation = englishWords
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        out = replacing(#"\b(?:\#(englishAlternation))\b,?"#, in: out, options: [.caseInsensitive])

        // One or more interjections at the start of a clause, plus a comma that
        // the removal would otherwise leave dangling.
        let chineseAlternation = chineseWords
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        out = replacing(
            #"(^|[，。！？；：、\s])(?:\#(chineseAlternation))+[，、,]?[ \t]*"#,
            in: out, withTemplate: "$1")

        // Nothing matched: leave the transcript exactly as it was, so a clean
        // dictation isn't re-spaced or re-capitalized.
        guard out != before else { return text }

        out = replacing(#"[ \t]{2,}"#, in: out, withTemplate: " ")
        out = replacing(#",\s*,"#, in: out, withTemplate: ",")
        out = replacing(#"\s+([,.!?;:])"#, in: out, withTemplate: "$1")
        out = replacing(#"([,.!?;:])\1+"#, in: out, withTemplate: "$1")
        out = replacing(#"^[\s,]+"#, in: out, withTemplate: "")
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)

        return capitalizeSentences(out)
    }

    private static func replacing(
        _ pattern: String, in text: String, withTemplate template: String = "",
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: template)
    }

    /// Uppercase the first letter, and the first letter after each sentence end,
    /// so removing a leading "Um" doesn't leave the sentence starting lowercase.
    /// Never lowercases anything that was already capital, and a sentence end
    /// only counts when whitespace follows it, so "example.com" stays as is.
    private static func capitalizeSentences(_ text: String) -> String {
        var chars = Array(text)
        var capitalizeNext = true
        var afterSentenceEnd = false
        for i in chars.indices {
            let c = chars[i]
            if capitalizeNext, c.isLetter {
                chars[i] = Character(c.uppercased())
                capitalizeNext = false
                afterSentenceEnd = false
            } else if ".!?".contains(c) {
                afterSentenceEnd = true
                capitalizeNext = false
            } else if c.isWhitespace {
                if afterSentenceEnd { capitalizeNext = true }
                afterSentenceEnd = false
            } else {
                capitalizeNext = false
                afterSentenceEnd = false
            }
        }
        return String(chars)
    }
}
