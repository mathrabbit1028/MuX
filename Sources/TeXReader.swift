import Foundation

extension String {
    var trimmedTeX: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func texReplace(_ pattern: String, _ replacement: String) -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
}

// The scanner always advances by whole characters. Probes for an optional
// argument or an environment restore the cursor if they do not match.
struct TeXReader {
    let chars: [Character]
    var i = 0
    init(_ text: String) { chars = Array(text) }
    var done: Bool { i >= chars.count }
    var here: Character? { done ? nil : chars[i] }
    func slice(_ start: Int) -> String { String(chars[start..<i]) }
    var rest: String { String(chars[i...]) }
    @discardableResult mutating func take(_ c: Character) -> Bool {
        if here != c { return false }
        i += 1
        return true
    }
    mutating func spaces() {
        while here?.isWhitespace == true { i += 1 }
    }
    @discardableResult mutating func command() -> String {
        guard take("\\"), !done else { return "" }
        let start = i
        while let c = here, c.isASCII && c.isLetter { i += 1 }
        if start == i { i += 1 }
        return slice(start)
    }
    mutating func group(_ optional: Bool = false) -> String? {
        let old = i
        spaces()
        let open: Character = optional ? "[" : "{"
        let close: Character = optional ? "]" : "}"
        guard take(open) else {
            i = old
            return nil
        }
        let start = i
        var depth = 1
        var braces = 0
        while let c = here {
            i += 1
            if c == "\\" {
                if !done { i += 1 }
                continue
            }
            if optional {
                if c == "{" { braces += 1 }
                if c == "}" { braces -= 1 }
                if braces > 0 { continue }
            }
            if c == open { depth += 1 }
            if c == close {
                depth -= 1
                if depth == 0 { return String(chars[start..<(i - 1)]) }
            }
        }
        i = old
        return nil
    }
    mutating func readLength() {
        let prefix = String(chars[i...].prefix(256))
        if let m = Syntax.rawLength.firstMatch(
            in: prefix, options: .anchored, range: NSRange(location: 0, length: prefix.utf16.count)),
            let range = Range(m.range, in: prefix)
        {
            i += prefix[range].count
        }
    }
    mutating func environment(_ name: String) -> String? {
        let start = i
        var stack = [name]
        func literal(_ value: String) -> Bool {
            Syntax.literals.contains(value.trimmingCharacters(in: CharacterSet(charactersIn: "*")))
        }
        while !done {
            guard here == "\\" else { i += 1; continue }
            let pos = i
            let cmd = command()
            if let current = stack.last, literal(current) {
                if cmd != "end" || group()?.trimmedTeX != current { continue }
                stack.removeLast()
            } else if cmd == "verb" {
                take("*")
                if let delimiter = here, !delimiter.isWhitespace {
                    i += 1
                    while let c = here, !c.isNewline { i += 1; if c == delimiter { break } }
                }
                continue
            } else if cmd == "begin", let key = group()?.trimmedTeX {
                stack.append(key)
            } else if cmd == "end", let key = group()?.trimmedTeX, key == stack.last {
                stack.removeLast()
            }
            if stack.isEmpty { return String(chars[start..<pos]) }
        }
        i = start
        return nil
    }
    mutating func formula() -> String? {
        let start = i
        guard take("$") else { return nil }
        let display = take("$")
        while !done {
            if here == "\\" {
                command()
                continue
            }
            if take("$") {
                if !display || take("$") { return slice(start) }
            } else {
                i += 1
            }
        }
        i = start + 1
        return nil
    }
    // Split rows, cells, or items only at top level, respecting e.g. \& and {a\\b}.
    func split(_ delimiter: String) -> [String] {
        var result = [String]()
        var cursor = self
        var start = i
        var depth = 0
        while !cursor.done {
            let pos = cursor.i
            if cursor.here == "{" { depth += 1 }
            if cursor.here == "}" { depth = max(0, depth - 1) }
            if cursor.here == "$", cursor.formula() != nil { continue }
            if cursor.i != pos { continue }
            if cursor.here == "\\" {
                let name = cursor.command()
                if name == "begin", let env = cursor.group() {
                    _ = cursor.environment(env)
                    continue
                }
                guard depth == 0 && delimiter == "\\" + name else { continue }
                if name == "\\" { _ = cursor.group(true) }
            } else {
                cursor.i += 1
                guard depth == 0 && String(chars[pos]) == delimiter else { continue }
            }
            result.append(String(chars[start..<pos]).trimmedTeX)
            start = cursor.i
        }
        result.append(String(chars[start...]).trimmedTeX)
        return result
    }
    // Some rich text exports escape Markdown punctuation and add a backslash
    // to every line. Require this signature on the preamble AND body before
    // undoing it. Ordinary TeX line breaks and the archived source stay intact.
    static func unwrapChatDocument(_ source: String) -> String {
        guard source.contains("\\begin{document}\\"), source.contains("\\documentclass") else { return source }
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let content = lines.filter { !$0.trimmedTeX.isEmpty }
        guard content.count >= 6,
            content.contains(where: { $0.trimmedTeX.hasPrefix("\\documentclass") && $0.hasSuffix("}\\") }),
            content.contains(where: { $0.trimmedTeX == "\\begin{document}\\" }),
            content.last?.trimmedTeX == "\\end{document}",
            content.dropLast().allSatisfy({ $0.hasSuffix("\\") }),
            content.contains("\\")
        else { return source }
        return lines.map { line in
            var s = line.hasSuffix("\\") ? String(line.dropLast()) : line
            if s.hasPrefix("\\=") || s.hasPrefix("\\+") { s.removeFirst() }
            for c in ["[", "]", "%", "$"] {
                s = s.replacingOccurrences(of: "\\\\" + c, with: "\\" + c)
            }
            return s.replacingOccurrences(of: "&#x20;", with: " ")
                .replacingOccurrences(of: "\\<", with: "<")
                .replacingOccurrences(of: "\\*", with: "*")
                .replacingOccurrences(of: "\\\\\\ ", with: "\\\\ ")
        }.joined(separator: "\n")
    }
    static func clean(_ source: String) -> String {
        var r = TeXReader(
            source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var s = ""
        var start = 0
        if r.take("\u{feff}") { start = r.i }
        while !r.done {
            if r.here == "\\" {
                if r.command() == "begin" {
                    var literal = r
                    if let env = literal.group(), ["verbatim", "verbatim*", "Verbatim", "lstlisting", "minted"].contains(env),
                        literal.environment(env) != nil { r = literal }
                }
                continue
            }
            if r.here == "%" {
                s += r.slice(start)
                while !r.done && !r.take("\n") { r.i += 1 }
                while r.take(" ") || r.take("\t") {}
                start = r.i
            } else {
                r.i += 1
            }
        }
        s += r.slice(start)
        return s
    }
}

struct TeXArchive: Codable, Equatable {
    var name: String
    var source: String
    var included = [String: String]()
    var notes = [String]()
    var macros = ""
    var keepsTextFrames: Bool?
    var headerImages: [String:Data]?
    var title: String { ((name as NSString).lastPathComponent as NSString).deletingPathExtension }
}
