import Foundation
import NaturalLanguage

/// Deterministic single-pass replacement of user replacement rules.
/// Matching is case-insensitive on source and preserves the stored target
/// casing. Overlapping sources prefer the longest; scanning advances past each
/// match so replacements never cascade (A→B then B→C in one pass).
enum ReplacementEngine {
    static func apply(in text: String, rules: [ReplacementRule]) -> String {
        let enabled = rules.filter { !$0.target.isEmpty }
        guard !text.isEmpty, !enabled.isEmpty else { return text }

        // Multi-char (and Latin) rules run via single-pass regex. Single Chinese
        // characters run afterwards on whole NLTokenizer word tokens so 胖→盘
        // replaces standalone 胖 in 胖帮我 but never touches 胖子 or 发胖.
        var multiRules: [ReplacementRule] = []
        var singleCJKMap: [String: String] = [:]
        for rule in enabled {
            var multiSources: [String] = []
            for source in rule.sources {
                if source.count == 1, let ch = source.first, isCJK(ch) {
                    singleCJKMap[source] = rule.target
                } else if !source.isEmpty {
                    multiSources.append(source)
                }
            }
            if !multiSources.isEmpty {
                multiRules.append(
                    ReplacementRule(
                        id: rule.id, sources: multiSources, target: rule.target,
                        isEnabled: true, source: rule.source,
                        createdAt: rule.createdAt, updatedAt: rule.updatedAt))
            }
        }

        let intermediate = applyMultiCharacter(in: text, rules: multiRules)
        if singleCJKMap.isEmpty { return intermediate }
        return applySingleCJKTokens(in: intermediate, mapping: singleCJKMap)
    }

    private static func applySingleCJKTokens(in text: String, mapping: [String: String]) -> String {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var replacements: [(range: Range<String.Index>, target: String)] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
            if token.count == 1, let target = mapping[token] {
                replacements.append((range, target))
            }
            return true
        }
        var result = text
        for item in replacements.reversed() {
            result.replaceSubrange(item.range, with: item.target)
        }
        return result
    }

    private static func applyMultiCharacter(in text: String, rules: [ReplacementRule]) -> String {
        var mapping: [String: String] = [:]
        var sources: [String] = []
        var seen = Set<String>()
        for rule in rules {
            for rawSource in rule.sources {
                let key = rawSource.lowercased()
                guard !key.isEmpty, !seen.contains(key) else { continue }
                seen.insert(key)
                mapping[key] = rule.target
                sources.append(rawSource)
            }
        }
        guard !sources.isEmpty else { return text }

        // NSRegularExpression tries alternatives left-to-right at the same start
        // index, so sorting longest-first makes longest match win.
        sources.sort { lhs, rhs in
            let lc = lhs.count, rc = rhs.count
            return lc != rc ? lc > rc : lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        let pattern = sources.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }

        let nsText = text as NSString
        let fullLength = nsText.length
        var cursor = 0
        var output = ""

        while cursor < fullLength {
            guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: cursor, length: fullLength - cursor))
            else {
                output += nsText.substring(from: cursor)
                break
            }

            if match.range.location > cursor {
                output += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }

            let matchedText = nsText.substring(with: match.range)
            let target = mapping[matchedText.lowercased()]
            if let target, shouldReplace(matchRange: match.range, in: text) {
                output += target
            } else {
                output += matchedText
            }
            cursor = NSMaxRange(match.range)
        }
        return output
    }

    static func isCJK(_ c: Character) -> Bool {
        for scalar in c.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v) || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
            {
                return true
            }
        }
        return false
    }

    /// Whole-word boundaries for Latin edges, contraction protection (never
    /// touch `don't` for a `don`/`Don` rule), possessive `'s` kept outside match
    /// so `John → Bob` turns `John's` into `Bob's`. CJK has no spaces, so CJK
    /// edges match by substring.
    private static func shouldReplace(matchRange: NSRange, in text: String) -> Bool {
        guard let range = Range(matchRange, in: text) else { return false }
        let matched = text[range]
        guard let first = matched.first, let last = matched.last else { return false }

        if !isCJK(first) && (first.isLetter || first.isNumber) {
            if range.lowerBound > text.startIndex {
                let before = text[text.index(before: range.lowerBound)]
                if before.isLetter || before.isNumber || before == "'" || before == "’" {
                    return false
                }
            }
        }

        if !isCJK(last) && (last.isLetter || last.isNumber) {
            if range.upperBound < text.endIndex {
                let after = text[range.upperBound]
                if after.isLetter || after.isNumber {
                    return false
                }
                if after == "'" || after == "’" {
                    let apostropheIdx = range.upperBound
                    let nextIdx = text.index(after: apostropheIdx)
                    guard nextIdx < text.endIndex else { return false }
                    let nextChar = text[nextIdx]
                    // Possessive `'s` stays outside the match and is preserved.
                    if nextChar == "s" || nextChar == "S" {
                        // If `s` is itself followed by another letter (e.g. 'st'),
                        // it's not a simple possessive.
                        let afterS = text.index(after: nextIdx)
                        if afterS < text.endIndex {
                            let c = text[afterS]
                            if c.isLetter || c.isNumber { return false }
                        }
                        return true
                    }
                    return false
                }
            }
        }
        return true
    }
}
