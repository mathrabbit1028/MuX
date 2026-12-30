import AppKit

struct EnvironmentPair {
    let start: Token
    let end: Token
    let items: [Token]
    var range: NSRange { NSUnionRange(start.range, end.range) }
    var body: NSRange { NSRange(location: start.end, length: end.start - start.end) }

    // Math and alignment engines still need the full expression as a single
    // typesetting unit. Project all its syntactic edges back into the editor.
    static func embedded(in t: Token, custom: Declarations) -> [EnvironmentPair] {
        guard t.latex?.edge == nil && t.latex?.boxEdge == nil,
              t.math > 0 || t.latex?.environment != nil || t.latex?.name == "delimited",
              t.text.contains("\\begin") else { return [] }
        let source = t.text as NSString
        let parts = Syntax.scan(source, custom, splitEnvironments: true, splitBoxes: true, includeStructuredEdges: true)
        var stack = [Token]()
        var result = [EnvironmentPair]()
        for offset in parts.keys.sorted() {
            let (length, tag) = parts[offset]!
            guard tag.environment != nil, let edge = tag.edge ?? tag.boxEdge else { continue }
            let raw = source.substring(with: NSRange(location: offset, length: length))
            let token = Token(text: raw, start: t.start+offset, length: length, style: t.style, latex: tag)
            if edge == .start { stack.append(token) }
            else if let first = stack.popLast(), first.latex?.environment == tag.environment {
                result.append(EnvironmentPair(start: first, end: token, items: []))
            }
        }
        return result
    }
}
extension Paper {
    func environmentPair(_ range: NSRange) -> EnvironmentPair? {
        guard range.length > 0 else { return nil }
        if let pair = gutterMarks.first(where: { $0.boundary?.range == range })?.embedded { return pair }
        var stack = [(Token, [Token])]()
        for t in tokens {
            guard let syntax = t.latex else { continue }
            let boundary = syntax.edge ?? (syntax.environment != nil ? syntax.boxEdge : nil)
            if boundary == .start {
                stack.append((t, []))
            } else if syntax.listItem {
                if let idx = stack.lastIndex(where: { Syntax.lists.contains($0.0.latex!.name) }) {
                    stack[idx].1.append(t)
                }
            } else if boundary == .end, let (first, items) = stack.popLast(),
                first.latex?.environment == syntax.environment
            {
                if t.range == range || first.range == range {
                    return EnvironmentPair(start: first, end: t, items: items)
                }
            }
        }
        return nil
    }
    func replacementName(_ source: String, for pair: EnvironmentPair) -> String? {
        let ns = source as NSString
        guard
            let m = Syntax.env.firstMatch(
                in: source, options: .anchored, range: NSRange(location: 0, length: ns.length)),
            ns.substring(with: m.range(at: 1)) == "begin"
        else { return nil }
        let name = ns.substring(with: m.range(at: 2))
        let sample = source + "\\end{\(name)}"
        guard
            let (n, syntax) = Syntax.scan(sample as NSString, custom, splitEnvironments: true, splitBoxes: true,
                includeStructuredEdges: true)[0],
            (syntax.edge ?? syntax.boxEdge) == .start, n == ns.length, syntax.name != "document",
            Syntax.lists.contains(syntax.name) == Syntax.lists.contains(pair.start.latex!.name)
        else { return nil }
        return name
    }
    func changeEnvironment(_ pair: EnvironmentPair, to source: String) {
        guard let storage = textStorage else { return }
        let first = pair.start
        let last = pair.end
        let body = NSRange(location: first.end, length: last.start - first.end)
        let value = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: body))
        if source.isEmpty {
            // Remove only this level's item markers. Preserve nested lists, rich
            // text, math and attachments as attributed content for undo.
            for item in pair.items.reversed() {
                let pos = item.start - body.location
                var end = item.end - body.location
                let ns = value.string as NSString
                while end < ns.length && ns.character(at: end) == 32 { end += 1 }
                let needBreak = pos > 0 && ns.character(at: pos - 1) != 10
                let separator = needBreak ? "\n" : ""
                value.replaceCharacters(in: NSRange(location: pos, length: end - pos),
                    with: NSAttributedString(string:separator, attributes:item.style.attrs))
            }
            if first.start == 0 || (string as NSString).character(at: first.start - 1) == 10,
                value.string.hasPrefix("\n")
            {
                value.deleteCharacters(in: NSRange(location: 0, length: 1))
            }
            if last.end == storage.length || (string as NSString).character(at: last.end) == 10,
                value.string.hasSuffix("\n")
            {
                value.deleteCharacters(in: NSRange(location: value.length - 1, length: 1))
            }
        } else {
            guard source != first.text, let name = replacementName(source, for: pair) else { return }
            value.insert(NSAttributedString(string: source, attributes: first.style.attrs), at: 0)
            value.append(NSAttributedString(string: "\\end{\(name)}", attributes: last.style.attrs))
        }
        window?.makeFirstResponder(self)
        editingMath = nil
        breakUndoCoalescing()
        guard shouldChangeText(in: pair.range, replacementString: value.string) else { return }
        storage.replaceCharacters(in: pair.range, with: value)
        setSelectedRange(NSRange(location: first.start + source.utf16.count, length: 0))
        didChangeText()
        moveTo(first.start + source.utf16.count)
        breakUndoCoalescing()
        undoManager?.setActionName(source.isEmpty ? "환경 해제" : "환경 수정")
        showCaret()
    }
}
