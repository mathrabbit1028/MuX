import AppKit

// A list is an ordinary LaTeX environment regardless of how it was inserted.
// Indices refer to the shared token array, never to a second text buffer.
struct ListScope {
    let start: Int
    let end: Int
    let items: [Int]
    static func collect(_ tokens: [Token], _ commands: [Int]) -> [ListScope] {
        var stack = [(Int, [Int])]()
        var result = [ListScope]()
        for i in commands {
            guard let s = tokens[i].latex else { continue }
            if s.name == "item", s.listItem, !stack.isEmpty {
                stack[stack.count - 1].1.append(i)
            } else if Syntax.lists.contains(s.name) {
                if s.edge == .start { stack.append((i, [])) }
                if s.edge == .end, let (first, items) = stack.popLast(),
                    ["itemize", "enumerate"].contains(s.name)
                {
                    result.append(ListScope(start: first, end: i, items: items))
                }
            }
        }
        return result
    }

    static func wrap(_ text: NSAttributedString, kind: String, style: Style) -> (NSAttributedString, NSRange) {
        var base = style
        base.list = nil
        let result = NSMutableAttributedString(string: "\\begin{\(kind)}\n\\item ", attributes: base.attrs)
        let first = result.length
        let source = text.string as NSString
        var cursor = 0
        while cursor < text.length {
            let row = source.lineRange(for: NSRange(location: cursor, length: 0))
            result.append(text.attributedSubstring(from: row))
            cursor = NSMaxRange(row)
            if cursor < text.length {
                result.append(NSAttributedString(string: "\\item ", attributes: base.attrs))
            }
        }
        let span = NSRange(location: first, length: result.length - first)
        if !result.string.hasSuffix("\n") { result.append(NSAttributedString(string: "\n", attributes: base.attrs)) }
        result.append(NSAttributedString(string: "\\end{\(kind)}", attributes: base.attrs))
        return (result, span)
    }
}

extension MuXDocument {
    // Migrate old paragraph-only lists once, retaining rich text and objects.
    func explicitLists() -> MuXDocument {
        guard runs.contains(where: { $0.style.list != nil }) else { return self }
        let result = NSMutableAttributedString()
        var i = 0
        while i < runs.count {
            var run = runs[i]
            guard let kind = run.style.list else {
                result.append(run.block?.string ?? NSAttributedString(string: run.text, attributes: run.style.attrs))
                i += 1
                continue
            }
            let value = NSMutableAttributedString()
            while i < runs.count, runs[i].style.list == kind {
                run = runs[i]
                run.style.list = nil
                value.append(run.block?.string ?? NSAttributedString(string: run.text, attributes: run.style.attrs))
                i += 1
            }
            let ends = value.string.hasSuffix("\n")
            if ends { value.deleteCharacters(in: NSRange(location: value.length - 1, length: 1)) }
            result.append(ListScope.wrap(value, kind: kind, style: run.style).0)
            if ends { result.append(NSAttributedString(string: "\n", attributes: run.style.attrs)) }
        }
        return MuXDocument.capture(result, settings)
    }
}

extension Editor {
    @objc func bullets() { toggleList("itemize") }
    @objc func numbers() { toggleList("enumerate") }
    func toggleList(_ kind: String) {
        guard paper.object == nil, paper.editingMath == nil else {
            NSSound.beep()
            return
        }
        window.makeFirstResponder(paper)
        paper.toggleList(kind)
        syncTools()
    }
}

extension Paper {
    func listScope(_ r: NSRange) -> ListScope? {
        listScopes.first {
            let open = tokens[$0.start], close = tokens[$0.end]
            // In compact source, the end of an outer item's text may be
            // exactly the start of a nested list's opening delimiter.
            if r.length == 0 { return open.end <= r.location && r.location <= close.start }
            return open.start <= r.location && NSMaxRange(r) <= close.end
        }
    }
    var listKind: String? { listScope(selectedRange()).flatMap { tokens[$0.start].latex?.name } }

    // Never leave "\itemWord" when backspacing at a paragraph boundary.
    func joinListItem(at selection: NSRange) -> Bool {
        guard selection.length == 0, let scope = listScope(selection),
            let index = scope.items.last(where: { tokens[$0].end <= selection.location }),
            tokens[index].text == "\\item"
        else { return false }
        let item = tokens[index]
        let ns = string as NSString
        let gap = NSRange(location: item.end, length: selection.location - item.end)
        guard gap.length < 256, ns.substring(with: gap).trimmedTeX.isEmpty else { return false }
        if scope.items.first == index {
            if let pair = environmentPair(tokens[scope.start].range) {
                changeEnvironment(pair, to: "")
                return true
            }
            return false
        }
        var start = item.start
        if start > 0 && ns.character(at: start - 1) == 10 { start -= 1 }
        let range = NSRange(location: start, length: selection.location - start)
        replaceBoxText(range, NSAttributedString(), selection: NSRange(location: start, length: 0), name: "목록 항목 합치기")
        moveTo(start)
        return true
    }

    func toggleList(_ kind: String) {
        guard let storage = textStorage else { return }
        let r = selectedRange()
        if let list = listScope(r), let pair = environmentPair(tokens[list.start].range) {
            let old = pair.start.latex!.name
            if old == kind {
                changeEnvironment(pair, to: "")
            } else {
                let next = pair.start.text.replacingOccurrences(
                    of: "{\(old)}", with: "{\(kind)}", options: .anchored,
                    range: pair.start.text.range(of: "{\(old)}"))
                let wasInside = r.location >= pair.start.end && NSMaxRange(r) <= pair.end.start
                changeEnvironment(pair, to: next)
                let offset = next.utf16.count - pair.start.length
                if wasInside {
                    setSelectedRange(NSRange(location: r.location + offset, length: r.length))
                } else if let current = listScopes.first(where: { tokens[$0.start].start == pair.start.start }) {
                    moveTo(current.items.first.map { tokens[$0].end } ?? tokens[current.start].end)
                }
            }
            selection()
            return
        }
        let ns = string as NSString
        var range = ns.paragraphRange(for: r)
        if range.length > 0 && ns.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        // Keep the enclosing box or environment around the list.
        if let pair = activeTextBox, let body = boxGroup(pair)?.body {
            let lower = max(range.location, body.location)
            let upper = min(NSMaxRange(range), NSMaxRange(body))
            guard lower <= upper else { return }
            range = NSRange(location: lower, length: upper - lower)
        }
        let content = storage.attributedSubstring(from: range)
        let (value, body) = ListScope.wrap(content, kind: kind, style: active)
        let offset = r.length == 0 ? min(body.length, max(0, r.location - range.location)) : 0
        let selection = NSRange(
            location: range.location + body.location + offset, length: r.length == 0 ? 0 : body.length)
        replaceBoxText(range, value, selection: selection, name: "목록 만들기")
        if selection.length == 0 { moveTo(selection.location) }
        showCaret()
    }

    func listReturn() {
        let r = selectedRange()
        guard let scope = listScope(r), let idx = scope.items.last(where: { tokens[$0].end <= r.location }),
            r.location <= tokens[scope.end].start, let storage = textStorage
        else {
            insertText("\n", replacementRange: r)
            return
        }
        let item = tokens[idx]
        let next = scope.items.first(where: { $0 > idx })
        let stop = tokens[next ?? scope.end].start
        let content = NSRange(location: item.end, length: stop - item.end)
        let text = string as NSString
        if text.substring(with: content).trimmedTeX.isEmpty, next == nil, item.text == "\\item" {
            let first = tokens[scope.start]
            let end = tokens[scope.end]
            let lone = scope.items.count == 1
            let start = lone ? first.start : item.start
            let range = NSRange(location: start, length: end.end - start)
            let value = NSMutableAttributedString()
            if !lone {
                value.append(storage.attributedSubstring(from: end.range))
                if end.end == storage.length || text.character(at: end.end) != 10 {
                    value.append(NSAttributedString(string: "\n", attributes: active.attrs))
                }
            }
            let pos = start + value.length + (!lone && !value.string.hasSuffix("\n") ? 1 : 0)
            replaceBoxText(range, value, selection: NSRange(location: pos, length: 0), name: "목록 끝내기")
            moveTo(pos)
        } else {
            let value = NSAttributedString(string: "\n\\item ", attributes: active.attrs)
            replaceBoxText(r, value, selection: NSRange(location: r.location + value.length, length: 0), name: "항목 추가")
            moveTo(r.location + value.length)
        }
        showCaret()
    }
}
