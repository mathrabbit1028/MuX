import AppKit

extension Paper {
    // A hand-written "\item가" is valid, but inserting an ASCII letter at
    // the start of its body would turn the marker into a different command.
    func separatedInput(_ input: Any, at range: NSRange) -> Any {
        guard !hasMarkedText(), editingMath == nil, range.location > 0,
            let first = ((input as? String) ?? (input as? NSAttributedString)?.string)?.first,
            first.isASCII && first.isLetter,
            commandIndices.contains(where: {
                let t = tokens[$0]
                return t.end == range.location && t.latex?.listItem == true && t.text.last?.isLetter == true
            }) else { return input }
        if let value = input as? NSAttributedString {
            let separated = NSMutableAttributedString(string: " ", attributes: typingAttributes)
            separated.append(value)
            return separated
        }
        return " " + (input as? String ?? "")
    }

    // Backspace/Delete in the body must not silently unwrap an environment
    // or remove a non-printing command. Explicit gutter edits remain separate.
    func deleteAcrossBoundary(_ offset: Int, backwards: Bool) -> Bool {
        let map = carets
        let adjacent = map.horizontal(offset, forward: !backwards)
        let other = adjacent?.offset ?? (backwards ? 0 : (textStorage?.length ?? 0))
        let span = NSRange(location: min(offset, other), length: abs(offset - other))
        guard span.length > 0 else { return false }
        let hidden = commandIndices.filter { i in
            let t = tokens[i]
            guard NSLocationInRange(t.start, span), let tag = t.latex else { return false }
            return tag.edge != nil || tag.boxEdge != nil || tag.listItem || tag.drawing != nil ||
                tag.name == "label" || (cells[i].w == 0 && tag.flow)
        }
        guard !hidden.isEmpty else { return false }
        if !backwards, hidden.count == 1, tokens[hidden[0]].latex?.listItem == true,
            let scope = listScope(NSRange(location: other, length: 0)),
            scope.items.first != hidden[0], joinListItem(at: NSRange(location: other, length: 0)) {
            return true
        }
        // A label can share a boundary with a real character. Remove only
        // that character and keep the label attached to its original side.
        if hidden.allSatisfy({ tokens[$0].latex?.name == "label" }),
            let glyph = tokens.first(where: {
                NSLocationInRange($0.start, span) && !$0.isSource && !$0.newline && $0.block == nil
            }) {
            insertText("", replacementRange: glyph.range)
            return true
        }
        if let adjacent {
            moveTo(adjacent.offset, upstream: adjacent.upstream)
            showCaret()
        }
        return true
    }

    // A visual selection can cross just one delimiter of a pair. Retain
    // those unmatched delimiters, with their structural whitespace and item
    // markers. Entirely selected pairs may be removed together.
    func retainedSyntax(in range: NSRange) -> NSAttributedString? {
        guard range.length > 0, range == bodySelection, range == selectedRange(),
            let storage = textStorage, NSMaxRange(range) <= storage.length else { return nil }
        var stack = [Int]()
        var keep = IndexSet()
        var items = [Int]()
        for i in commandIndices where NSLocationInRange(tokens[i].start, range) {
            guard let tag = tokens[i].latex else { continue }
            if let edge = tag.edge ?? tag.boxEdge {
                if edge == .start { stack.append(i) }
                else if stack.popLast() == nil { keep.insert(i) }
            } else if tag.listItem {
                if !stack.contains(where: { Syntax.lists.contains(tokens[$0].latex!.name) }) {
                    items.append(i)
                }
            } else if tag.name == "label" { keep.insert(i) }
        }
        for i in stack { keep.insert(i) }
        if !keep.isEmpty {
            for i in items { keep.insert(i) }
            for i in stack where Syntax.lists.contains(tokens[i].latex!.name) {
                if let first = listScopes.first(where: { $0.start == i })?.items.first,
                    NSLocationInRange(tokens[first].start, range) { keep.insert(first) }
            }
        }
        guard !keep.isEmpty else { return nil }
        let skipped = TeX.separators(in: tokens)
        var indices = keep
        for i in keep {
            if i > 0 && tokens[i-1].newline && NSLocationInRange(tokens[i-1].start, range) {
                indices.insert(i-1)
            }
            var j = i+1
            while skipped.contains(j) && NSLocationInRange(tokens[j].start, range) {
                indices.insert(j)
                j += 1
            }
        }
        let result = NSMutableAttributedString()
        for i in indices { result.append(storage.attributedSubstring(from: tokens[i].range)) }
        return result
    }

    func replaceAcrossBoundaries(_ range: NSRange, with input: Any) -> Bool {
        guard let storage = textStorage, let keep = retainedSyntax(in: range) else { return false }
        let value = NSMutableAttributedString()
        if let text = input as? NSAttributedString { value.append(text) }
        else if let text = input as? String { value.append(NSAttributedString(string: text, attributes: active.attrs)) }
        else { return false }
        let cursor = range.location + value.length
        value.append(keep)
        if !value.isEqual(to: storage.attributedSubstring(from: range)) {
            replaceBoxText(range, value, selection: NSRange(location: cursor, length: 0), name: "본문 편집")
        }
        moveTo(cursor)
        return true
    }
}
