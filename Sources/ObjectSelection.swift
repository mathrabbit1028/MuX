import AppKit

extension Paper {
    var picked: [NSRange] {
        if !picks.isEmpty { return picks }
        if let k = selectedObject { return [tokens[k].range] }
        if selectedRange().length == 0, let pair = activeTextBox { return [pair.range] }
        return []
    }
    var pickedBlocks: [Block] {
        let items = picked
        guard !items.isEmpty else { return [] }
        let keys = Set(items)
        return tokens.compactMap { $0.block != nil && keys.contains($0.range) ? $0.block : nil }
    }
    func frameList(_ item: NSRange) -> [CGRect] {
        if let i = tokens.firstIndex(where: { $0.range == item && $0.block != nil }), cells.indices.contains(i) {
            return blockAreas(i)
        }
        return measuredBoxes().filter { $0.0.range == item }.map(\.1)
    }
    func itemAt(_ point: CGPoint) -> NSRange? {
        let boxes = measuredBoxes()
        func box(_ fixed: Bool) -> NSRange? {
            boxes.first(where: { pair, rect in
                (pair.start.style.frameEdit?.position != nil) == fixed
                    && (rect.insetBy(dx: -3, dy: -3).contains(point)
                        || (activeTextBox?.range == pair.range && grip(rect).contains(point)))
            })?.0.range
        }
        for fixed in [true, false] {
            if fixed, let b = box(true) { return b }
            for i in tokens.indices.reversed()
            where tokens[i].block != nil && (tokens[i].block?.position != nil) == fixed {
                if matchingLayout(i) != nil
                    && blockAreas(i).contains(where: {
                        $0.insetBy(dx: -3, dy: -3).contains(point) || grip($0).contains(point)
                    })
                {
                    return tokens[i].range
                }
            }
        }
        return box(false)
    }
    func selectItems(_ items: [NSRange]) {
        picks = []
        guard let focus = items.last else {
            moveTo(activeTextBox?.end.end ?? selectedRange().location)
            return
        }
        if let group = boxGroups.first(where: { $0.pair.range == focus }) {
            moveTo(group.body.location)
        } else {
            photoIndex = 0
            selectedSpan = Span(0, 0)
            anchor = focus.location
            setSelectedRange(focus)
        }
        picks = items
        selection()
    }
    func togglePick(_ range: NSRange) {
        var items = picked
        if let j = items.firstIndex(of: range) {
            items.remove(at: j)
        } else {
            // A box owns all its contents. Never remove/copy a nested object twice.
            items.removeAll { NSIntersectionRange($0, range).length > 0 }
            items.append(range)
        }
        selectItems(items)
    }
    func drawPicked() {
        if let drag = selectionDrag, !drag.placements.isEmpty {
            for (item, p) in zip(drag.items, drag.placements) {
                _ = drawPlacement(p, from: item.frame, page: item.origin.page, photo: false)
            }
            return
        }
        for item in picks {
            for rect in frameList(item) {
                accentInk.withAlphaComponent(0.08).setFill()
                rect.fill()
                accentInk.setStroke()
                let path = NSBezierPath(rect: rect.insetBy(dx: -1.5, dy: -1.5))
                path.lineWidth = 1.7
                path.stroke()
                drawGrip(rect)
            }
        }
    }
    // Edit only the selected ranges. Text and styles between objects are
    // copied verbatim and NSTextView registers the operation as one undo.
    func replaceItems(_ items: [NSRange], with value: NSAttributedString, name: String) {
        let ranges = items.sorted { $0.location < $1.location }
        guard let first = ranges.first, let last = ranges.last, let storage = textStorage,
            NSMaxRange(last) <= storage.length
        else { return }
        let span = NSUnionRange(first, last)
        let copy = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        for r in ranges.reversed() {
            copy.deleteCharacters(in: NSRange(location: r.location - span.location, length: r.length))
        }
        copy.insert(value, at: 0)
        picks = []
        photoIndex = 0
        selectedSpan = Span(0, 0)
        let focus = NSRange(location: first.location, length: value.length == 1 && value.string == marker ? 1 : 0)
        replaceBoxText(span, copy, selection: focus, name: name)
        typingAttributes = Style.body.attrs
    }
    func deletePicked() {
        replaceItems(picked, with: NSAttributedString(string: ""), name: "개체 삭제")
    }
}

extension NSEvent {
    func clipboardShortcut(in editor: NSTextView) -> Bool {
        let flags = modifierFlags.intersection([.control, .command, .option, .shift])
        guard !editor.hasMarkedText(), flags == .control || flags == .command else { return false }
        switch keyCode {
        case 8: editor.copy(nil)
        case 9: editor.paste(nil)
        case 7: editor.cut(nil)
        default: return false
        }
        return true
    }
}

private let muxClipboard = NSPasteboard.PasteboardType("local.mux.editable-objects")
private struct ObjectClip: Codable {
    var runs: [Run]
    var objects: Bool
    var cut: Bool
}
extension Paper {
    var copyRanges: [NSRange] {
        let items = picked
        if !items.isEmpty { return items.sorted { $0.location < $1.location } }
        let r = selectedRange()
        if r.length > 0
            && (tokens.contains(where: { $0.block != nil && NSLocationInRange($0.start, r) })
                || boxGroups.contains(where: { NSIntersectionRange($0.pair.range, r) == $0.pair.range }))
        {
            return [r]
        }
        return []
    }
    func copyObjects(cut: Bool) -> Bool {
        let items = copyRanges
        guard !items.isEmpty, let storage = textStorage else { return false }
        let value = NSMutableAttributedString()
        for r in items {
            if value.length > 0 { value.append(NSAttributedString(string: "\n", attributes: Style.body.attrs)) }
            value.append(storage.attributedSubstring(from: r))
        }
        let runs = MuXDocument.capture(value, Settings()).runs
        let board = objectBoard
        let clip = ObjectClip(runs: runs, objects: !picked.isEmpty, cut: cut)
        guard let data = try? JSONEncoder().encode(clip) else {
            NSSound.beep()
            return true
        }
        let plain = runs.map { run -> String in
            guard let b = run.block else { return run.text }
            if let grid = b.grid { return grid.values.map { $0.joined(separator: "\t") }.joined(separator: "\n") }
            return b.caption.isEmpty
                ? b.photos.map { $0.caption.isEmpty ? ($0.grid == nil ? "그림" : "표") : $0.caption }.joined(
                    separator: "\n") : b.caption
        }.joined()
        let item = NSPasteboardItem()
        guard item.setData(data, forType: muxClipboard) else {
            NSSound.beep()
            return true
        }
        item.setString(plain, forType: .string)
        if runs.count == 1, let b = runs[0].block, b.photos.count == 1 {
            item.setData(b.photos[0].png, forType: .png)
        }
        board.clearContents()
        guard board.writeObjects([item]) else {
            NSSound.beep()
            return true
        }
        if cut { replaceItems(items, with: NSAttributedString(string: ""), name: "개체 오려두기") }
        return true
    }
    func pasteObjects() -> Bool {
        let board = objectBoard
        guard let data = board.data(forType: muxClipboard) else { return false }
        guard let clip = try? JSONDecoder().decode(ObjectClip.self, from: data),
            !clip.runs.isEmpty,
            clip.runs.allSatisfy({
                $0.style.valid
                    && ($0.block == nil ? !$0.text.contains(marker) : $0.text == marker && $0.block!.valid)
            })
        else {
            NSSound.beep()
            return true
        }
        var target = selectedRange()
        if let last = picked.max(by: { $0.location < $1.location }) {
            target = NSRange(location: NSMaxRange(last), length: 0)
        }
        let doc = MuXDocument(runs: clip.runs)
        var used = Set(MuXDocument.capture(attributedString(), Settings()).labels)
        var renames = [String: String]()
        for key in doc.labels {
            var name = key
            var n = 2
            while used.contains(name) {
                let suffix = "-\(n)"
                name = String(key.prefix(80 - suffix.count)) + suffix
                n += 1
            }
            used.insert(name)
            if name != key { renames[key] = name }
        }
        let value = NSMutableAttributedString()
        if board.changeCount != pastedChange { pasteStep = clip.cut ? 0 : 1 } else { pasteStep = 1 + pasteStep % 8 }
        let offset = 14 * CGFloat(pasteStep)
        func shifted(_ place: Placement?) -> Placement? {
            guard var p = place else { return nil }
            if !pages.isEmpty { p.page = min(p.page, pages.count - 1) }
            if pages.indices.contains(p.page) {
                p.x = min(max(0, pages[p.page].width / zoom - p.width), p.x + offset)
                p.y = min(max(0, pages[p.page].height / zoom - 30), p.y + offset)
            }
            return p
        }
        for run in clip.runs {
            if var b = run.block {
                b.label = renames[b.label] ?? b.label
                b.position = shifted(b.position)
                b.aliases = b.aliases?.map { renames[$0] ?? $0 }
                for i in b.photos.indices {
                    b.photos[i].id = UUID()
                    b.photos[i].aliases = b.photos[i].aliases?.map { renames[$0] ?? $0 }
                    if let key = b.photos[i].label { b.photos[i].label = renames[key] ?? key }
                    b.photos[i].originalPosition = shifted(b.photos[i].originalPosition)
                }
                value.append(b.string)
            } else {
                var style = run.style
                if let p = style.frameEdit?.position { style.frameEdit?.position = shifted(p) }
                value.append(NSAttributedString(string: run.text, attributes: style.attrs))
            }
        }
        if !renames.isEmpty {
            let re = try! NSRegularExpression(pattern: #"\\(?:label|ref|eqref|pageref)\{([^{}]+)\}"#)
            for m in re.matches(in: value.string, range: NSRange(location: 0, length: value.length)).reversed() {
                let r = m.range(at: 1)
                if let next = renames[(value.string as NSString).substring(with: r)] {
                    value.replaceCharacters(in: r, with: next)
                }
            }
        }
        picks = []
        let end = target.location + value.length
        if replaceAcrossBoundaries(target, with: value) { return true }
        replaceBoxText(target, value, selection: NSRange(location: end, length: 0), name: "개체 붙여넣기")
        pastedChange = board.changeCount
        typingAttributes = Style.body.attrs
        if clip.objects {
            let candidates = tokens.filter { $0.block != nil }.map(\.range) + boxGroups.map { $0.pair.range }
            var items = [NSRange]()
            for r in candidates.sorted(by: { $0.location < $1.location })
            where r.location >= target.location && NSMaxRange(r) <= end {
                if let last = items.last, NSMaxRange(last) > r.location { continue }
                items.append(r)
            }
            if !items.isEmpty { selectItems(items) }
        }
        return true
    }
}

struct SelectionDrag {
    struct Item {
        let index: Int
        let frame: CGRect
        let origin: Placement
    }
    let focus: NSRange
    let start: CGPoint
    let items: [Item]
    var placements: [Placement] = []
}

extension Paper {
    func startSelectionDrag(_ point: CGPoint) -> Bool {
        guard picks.count > 1,
            let hit = picks.first(where: { r in
                frameList(r).contains { $0.contains(point) || grip($0).contains(point) }
            })
        else { return false }
        var items = [SelectionDrag.Item]()
        for r in picks {
            let frames = frameList(r)
            guard let index = tokens.firstIndex(where: { $0.start == r.location }),
                let rect = frames.first(where: { $0.contains(point) || grip($0).contains(point) }) ?? frames.first,
                let page = pages.firstIndex(where: { $0.intersects(rect) })
            else { return false }
            let p =
                tokens[index].block?.position ?? tokens[index].style.frameEdit?.position
                ?? Placement(
                    page: page, x: (rect.minX - pages[page].minX) / zoom, y: (rect.minY - pages[page].minY) / zoom,
                    width: rect.width / zoom)
            guard pages.indices.contains(p.page) else { return false }
            items.append(SelectionDrag.Item(index: index, frame: rect, origin: p))
        }
        selectionDrag = SelectionDrag(focus: hit, start: point, items: items)
        return true
    }

    func dragSelection(to point: CGPoint) {
        guard var drag = selectionDrag else { return }
        let dx = point.x - drag.start.x
        let dy = point.y - drag.start.y
        guard hypot(dx, dy) > 2 || !drag.placements.isEmpty else { return }
        NSCursor.closedHand.set()
        drag.placements = drag.items.map { item in
            let mid = CGPoint(x: item.frame.midX, y: item.frame.midY)
            let next = moved(item.origin, from: mid, to: CGPoint(x: mid.x + dx, y: mid.y + dy))
            return bounded(next, source: item.frame, photo: false)
        }
        selectionDrag = drag
        needsDisplay = true
    }
    func finishSelectionDrag() {
        guard let drag = selectionDrag else { return }
        selectionDrag = nil
        defer {
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        guard !drag.placements.isEmpty else {
            selectItems([drag.focus])
            return
        }
        let ranges = picks
        guard let storage = textStorage, let first = ranges.first, ranges.count == drag.items.count else { return }
        let span = ranges.reduce(first) { NSUnionRange($0, $1) }
        let result = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        for (item, position) in zip(drag.items, drag.placements) {
            let t = tokens[item.index]
            let local = NSRange(location: t.start - span.location, length: t.length)
            if var block = t.block {
                block.position = position
                block.inlineWidth = nil
                result.replaceCharacters(in: local, with: block.string)
            } else {
                var style = t.style
                var edit = style.frameEdit ?? FrameEdit()
                edit.position = position
                edit.inlineWidth = nil
                style.frameEdit = edit
                result.setAttributes(style.attrs, range: local)
            }
        }
        replaceBoxText(span, result, selection: selectedRange(), name: "개체 함께 이동")
        selectItems(ranges)
    }
}
