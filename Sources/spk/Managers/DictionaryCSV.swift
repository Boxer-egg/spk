import Foundation

/// Minimal CSV serializer/parser for dictionary interchange. Supports quoted
/// fields, escaped double quotes, embedded commas and CRLF line endings.
enum DictionaryCSV {
    static func encode(rules: [ReplacementRule], terms: [VocabularyTerm]) -> String {
        var rows: [[String]] = [["type", "text", "target"]]
        for rule in rules {
            rows.append(["rule", rule.sources.joined(separator: ", "), rule.target])
        }
        for term in terms {
            rows.append(["term", term.term, ""])
        }
        return rows.map { row in
            row.map { field in
                if field.contains(",") || field.contains("\"") || field.contains("\n") {
                    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return field
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    static func decode(_ raw: String) -> (terms: [String], rules: [(sources: String, target: String)]) {
        let rows = parseRows(raw)
        var terms: [String] = []
        var rules: [(String, String)] = []
        for row in rows {
            guard row.count >= 2 else { continue }
            let type = row[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard type != "type" else { continue }  // header
            if type == "term" {
                let t = row[1]
                if !t.isEmpty { terms.append(t) }
            } else if type == "rule", row.count >= 3 {
                let sources = row[1]
                let target = row[2]
                if !sources.isEmpty && !target.isEmpty {
                    rules.append((sources, target))
                }
            }
        }
        return (terms, rules)
    }

    private static func parseRows(_ raw: String) -> [[String]] {
        // Normalize CRLF first: in Swift, "\r\n" is a single Character grapheme
        // cluster, so character-wise "\n"/"\r" comparisons would miss it.
        let lfNormalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var inQuotes = false
        let text = lfNormalized.hasPrefix("\u{FEFF}") ? String(lfNormalized.dropFirst()) : lfNormalized
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" && field.isEmpty {
                    inQuotes = true
                } else if c == "," {
                    row.append(field)
                    field = ""
                } else if c == "\n" {
                    row.append(field)
                    field = ""
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    row = []
                } else {
                    field.append(c)
                }
            }
            i += 1
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }
}
