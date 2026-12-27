import Foundation

/// Extracts local `(source, target)` correction candidates from text a user
/// manually edited after dictation. Pure Swift + Foundation so it is unit-tested
/// without Accessibility or windows.
enum CorrectionDiff {
    private static let maxTokens = 700

    private static let stopwords: Set<String> = [
        // English function words
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "to", "of", "and", "or",
        "in", "on", "at", "for", "with", "by", "it", "its", "this", "that", "i", "you", "he",
        "she", "we", "they", "not", "no", "yes", "can", "do", "have", "has",
        // Chinese function / common question words
        "的", "了", "呢", "吗", "啊", "吧", "是", "在", "我", "你", "他", "她", "它", "很",
        "就", "都", "也", "还", "和", "与", "什么", "怎么", "为什么", "这个", "那个", "可以",
    ]

    struct Token {
        enum Kind { case word, cjk, space, punct }
        let kind: Kind
        let text: String
        let range: Range<String.Index>

        var lcsKey: String { kind == .space ? " " : text }
    }

    static func extract(original: String, corrected: String, maxResults: Int = 2) -> [(source: String, target: String)] {
        guard original != corrected, !original.isEmpty, !corrected.isEmpty else { return [] }
        let a = tokenize(original)
        let b = tokenize(corrected)
        guard a.count <= maxTokens, b.count <= maxTokens, !a.isEmpty, !b.isEmpty else { return [] }

        let ops = lcsOps(a.map(\.lcsKey), b.map(\.lcsKey))
        let hunks = changeHunks(ops)
        var results: [(String, String)] = []
        var seen = Set<String>()

        for hunk in hunks {
            let sourceRaw = hunk.oStart < hunk.oEnd ? String(original[a[hunk.oStart].range.lowerBound..<a[hunk.oEnd - 1].range.upperBound]) : ""
            let targetRaw = hunk.cStart < hunk.cEnd ? String(corrected[b[hunk.cStart].range.lowerBound..<b[hunk.cEnd - 1].range.upperBound]) : ""
            let cleanSource = cleanEdges(sourceRaw)
            let cleanTarget = cleanEdges(targetRaw)
            guard isLearnable(source: cleanSource, target: cleanTarget) else { continue }
            let dedupeKey = cleanSource.lowercased() + "\u{0}" + cleanTarget.lowercased()
            guard !seen.contains(dedupeKey) else { continue }
            seen.insert(dedupeKey)
            results.append((cleanSource, cleanTarget))
            if results.count >= maxResults { break }
        }
        return results
    }

    static func cleanEdges(_ raw: String) -> String {
        var set = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        set.formUnion(CharacterSet(charactersIn: "“”‘’\"'·—–、"))
        return raw.trimmingCharacters(in: set)
    }

    static func isLearnable(source: String, target: String) -> Bool {
        guard !source.isEmpty, !target.isEmpty, source != target else { return false }
        guard !source.contains("\n"), !target.contains("\n") else { return false }
        guard !isPinyinLikePair(source: source, target: target) else { return false }
        guard source.contains(where: { $0.isLetter }), target.contains(where: { $0.isLetter }) else { return false }

        let hasCJK = source.contains(where: ReplacementEngine.isCJK) || target.contains(where: ReplacementEngine.isCJK)
        if hasCJK {
            // Single-character CJK rules over-match everywhere (no word spaces).
            guard source.count >= 2, target.count >= 2 else { return false }
            guard source.count <= 24, target.count <= 24 else { return false }
        } else {
            let srcWords = source.split(separator: " ").count
            let dstWords = target.split(separator: " ").count
            guard srcWords <= 3, dstWords <= 3, source.count <= 60, target.count <= 60 else { return false }
        }

        let srcKey = source.lowercased()
        let dstKey = target.lowercased()
        guard !stopwords.contains(srcKey), !stopwords.contains(dstKey) else { return false }
        // Avoid learning pure tone/particle phrasing like 什么呢→啥呢.
        guard srcKey != "什么" && dstKey != "啥" else { return false }
        return true
    }

    /// True for pairs like `显示` → `xian shi`: a pure-Chinese source replaced
    /// by an uncommitted, space-separated lowercase Pinyin buffer from an IME.
    /// Real English phrase corrections (e.g. 萨布莱姆test → sublime text) are
    /// not flagged: their source contains Latin letters or a token is a full
    /// English word longer than a Pinyin syllable.
    static func isPinyinLikePair(source: String, target: String) -> Bool {
        guard source.contains(where: ReplacementEngine.isCJK),
            !source.contains(where: { $0.isASCII && ($0.isLetter || $0.isNumber) }),
            !target.contains(where: ReplacementEngine.isCJK),
            target.contains(" "),
            target == target.lowercased()
        else { return false }
        let tokens = target.split(separator: " ")
        guard !tokens.isEmpty else { return false }
        return tokens.allSatisfy { token in
            guard (1...6).contains(token.count) else { return false }
            return token.unicodeScalars.allSatisfy { (97...122).contains($0.value) }
        }
    }

    private static func tokenize(_ s: String) -> [Token] {
        var tokens: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            let nextIdx = s.index(after: i)
            if ReplacementEngine.isCJK(c) {
                tokens.append(Token(kind: .cjk, text: String(c), range: i..<nextIdx))
                i = nextIdx
            } else if c.isLetter || c.isNumber {
                var end = nextIdx
                while end < s.endIndex {
                    let nc = s[end]
                    if (nc.isLetter || nc.isNumber) && !ReplacementEngine.isCJK(nc) {
                        end = s.index(after: end)
                    } else if nc == "'" || nc == "’" {
                        let afterApostrophe = s.index(after: end)
                        if afterApostrophe < s.endIndex, s[afterApostrophe].isLetter {
                            end = s.index(after: afterApostrophe)
                            continue
                        }
                        break
                    } else {
                        break
                    }
                }
                tokens.append(Token(kind: .word, text: String(s[i..<end]), range: i..<end))
                i = end
            } else if c.isWhitespace {
                var end = nextIdx
                while end < s.endIndex, s[end].isWhitespace {
                    end = s.index(after: end)
                }
                tokens.append(Token(kind: .space, text: " ", range: i..<end))
                i = end
            } else {
                tokens.append(Token(kind: .punct, text: String(c), range: i..<nextIdx))
                i = nextIdx
            }
        }
        return tokens
    }

    private struct Hunk {
        var oStart: Int
        var oEnd: Int
        var cStart: Int
        var cEnd: Int
    }

    private enum Op { case equal(Int, Int), del(Int), ins(Int) }

    private static func lcsOps(_ a: [String], _ b: [String]) -> [Op] {
        let n = a.count, m = b.count
        let width = m + 1
        var dp = [Int](repeating: 0, count: (n + 1) * width)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i * width + j] = dp[(i + 1) * width + (j + 1)] + 1
                } else {
                    dp[i * width + j] = max(dp[(i + 1) * width + j], dp[i * width + (j + 1)])
                }
            }
        }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                ops.append(.equal(i, j)); i += 1; j += 1
            } else if i < n, j < m, dp[(i + 1) * width + j] >= dp[i * width + (j + 1)] {
                ops.append(.del(i)); i += 1
            } else if j < m {
                ops.append(.ins(j)); j += 1
            } else {
                ops.append(.del(i)); i += 1
            }
        }
        return ops
    }

    private static func changeHunks(_ ops: [Op]) -> [Hunk] {
        var hunks: [Hunk] = []
        var oStart: Int?, cStart: Int?
        var oEnd = 0, cEnd = 0
        var lastA = 0, lastB = 0

        func flush() {
            guard oStart != nil || cStart != nil else { return }
            hunks.append(
                Hunk(oStart: oStart ?? lastA, oEnd: oEnd, cStart: cStart ?? lastB, cEnd: cEnd))
            oStart = nil
            cStart = nil
        }

        for op in ops {
            switch op {
            case .equal(let i, let j):
                flush()
                lastA = i + 1
                lastB = j + 1
            case .del(let idx):
                if oStart == nil { oStart = idx; cStart = lastB }
                oEnd = idx + 1
                lastA = idx + 1
            case .ins(let idx):
                if cStart == nil { cStart = idx; oStart = lastA }
                cEnd = idx + 1
                lastB = idx + 1
            }
        }
        flush()
        return hunks
    }
}
