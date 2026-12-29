import Foundation

// Delimiters use source offsets, never the PDF sort order. Children finish
// before parents, including when the two have the same environment name.
enum EnvironmentTree {
    struct Pair {
        let name: String
        let open, close: NSRange
        var key: String { name.trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
    }
    // Share the same identifiers across import, declarations and the popup.
    // Explicit Unicode names work in XeTeX, including Hangul and combining marks.
    static let identifier = #"[\p{L}\p{M}\p{N}@_:.+*-]+"#
    static let tags = try! NSRegularExpression(pattern: #"\\(?:(begin|end)\s*\{(\#(EnvironmentTree.identifier))\}|verb\*?(?![A-Za-z]))"#)
    static func pairs(in text: NSString) -> [Pair] {
        guard text.range(of: "\\begin").location != NSNotFound else { return [] }
        return scan(text).0
    }
    static func unclosed(in text: NSString) -> Int { scan(text).1 }
    private static func scan(_ text: NSString) -> ([Pair],Int) {
        var result = [Pair]()
        var unmatched = 0
        var stack = [(name: String, range: NSRange, literal: Bool)]()
        var skip = 0
        for tag in tags.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            let pos = tag.range.location
            if pos < skip { continue }
            var start = pos
            while start > 0 && text.character(at: start-1) == 92 { start -= 1 }
            if (pos-start) % 2 == 1 { continue }
            if tag.range(at: 1).location == NSNotFound {
                if stack.last?.literal == true { continue }
                let i = NSMaxRange(tag.range)
                guard i < text.length, text.character(at: i) > 32 else { continue }
                let delimiter = text.character(at: i)
                skip = i + 1
                while skip < text.length {
                    let c = text.character(at: skip)
                    skip += 1
                    if c == delimiter || c == 10 || c == 13 { break }
                }
                continue
            }
            let name = text.substring(with: tag.range(at: 2))
            let opening = text.substring(with: tag.range(at: 1)) == "begin"
            if let parent = stack.last, parent.literal, opening || name != parent.name { continue }
            if opening {
                let key = name.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                stack.append((name, tag.range, Syntax.literals.contains(key)))
            } else if let parent = stack.last, name == parent.name {
                stack.removeLast()
                result.append(Pair(name: name, open: parent.range, close: tag.range))
            } else { unmatched += 1 }
        }
        return (result,unmatched+stack.count)
    }
}

extension Array where Element == Token {
    // Index every edge once. Renderers consume subtrees without changing the
    // token array used by hit-testing, selection, or the environment editor.
    func environmentEnds() -> [Int: Int] {
        var result = [Int:Int]()
        var stack = [Int]()
        for (i, t) in enumerated() {
            guard let tag = t.latex, let name = tag.environment, let edge = tag.edge ?? tag.boxEdge else { continue }
            if edge == .start { stack.append(i) }
            else if let first = stack.last, self[first].latex?.environment == name {
                result[first] = i
                stack.removeLast()
            }
        }
        return result
    }
}
