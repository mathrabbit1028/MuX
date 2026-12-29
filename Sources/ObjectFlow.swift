import AppKit

struct MovingBox {
    let pair: EnvironmentPair
    let start: CGPoint
    let frame: CGRect
    let origin: Placement
    var target: Placement?
}

extension Paper {
    var treatsAsText: Bool {
        if let block = object { return block.inText }
        return activeTextBox?.start.style.frameEdit?.inText == true
    }

    func moved(_ original: Placement, from start: CGPoint, to point: CGPoint) -> Placement {
        guard pages.indices.contains(original.page) else { return original }
        var p = original
        p.page =
            pages.indices.min { i, j in
                max(0, pages[i].minY - point.y, point.y - pages[i].maxY)
                    < max(0, pages[j].minY - point.y, point.y - pages[j].maxY)
            } ?? original.page
        p.x += (point.x - start.x + pages[original.page].minX - pages[p.page].minX) / zoom
        p.y += (point.y - start.y + pages[original.page].minY - pages[p.page].minY) / zoom
        return p
    }

    func boxOrigin(_ pair: EnvironmentPair, _ rect: CGRect) -> Placement? {
        guard let page = pages.firstIndex(where: { $0.intersects(rect) }) else { return nil }
        return Placement(
            page: page, x: max(0, (rect.minX - pages[page].minX) / zoom),
            y: max(0, (rect.minY - pages[page].minY) / zoom), width: max(20, rect.width / zoom),
            reserve: pair.start.style.frameEdit?.position?.reserve ?? true)
    }

    func setBoxPlacement(_ pair: EnvironmentPair, position: Placement?, inlineWidth: CGFloat? = nil) {
        guard let group = boxGroup(pair) else { return }
        var edit = group.pair.start.style.frameEdit ?? FrameEdit()
        edit.position = position
        edit.inlineWidth = inlineWidth
        applyBoxEdits(group, changes: [group.layers[0]: edit])
    }

    func startBoxMove(_ point: CGPoint, _ pair: EnvironmentPair, _ rect: CGRect) {
        guard let p = boxOrigin(pair, rect) else { return }
        if activeTextBox?.range != pair.range || selectedRange().length > 0 {
            moveTo(boxGroup(pair)?.body.location ?? pair.start.end)
        }
        picks = [pair.range]
        boxMove = MovingBox(pair: pair, start: point, frame: rect, origin: p)
        NSCursor.closedHand.set()
    }

    func moveBox(to point: CGPoint) {
        guard var drag = boxMove, hypot(point.x - drag.start.x, point.y - drag.start.y) > 1 || drag.target != nil
        else { return }
        let p = moved(drag.origin, from: drag.start, to: point)
        drag.target = bounded(p, source: drag.frame, photo: false)
        boxMove = drag
        needsDisplay = true
    }

    func finishBoxMove() {
        guard let drag = boxMove else { return }
        boxMove = nil
        if let p = drag.target { setBoxPlacement(drag.pair, position: p) }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    // A floating object still has a source token at its old insertion point.
    // On return to the paragraph, move the complete attributed range in one
    // undo step. Never split a command, formula or nested environment.
    private func reanchor(_ range: NSRange, at p: Placement, replacement: NSAttributedString) -> Bool {
        guard let storage = textStorage, pages.indices.contains(p.page), cells.count == tokens.count,
            let origin = tokens.firstIndex(where: { $0.start == range.location }),
            let layout = layoutPDF, layout.tokens.count == tokens.count
        else { return false }
        var stack = [Int]()
        var scope = [Int?]()
        for (i, t) in tokens.enumerated() {
            scope.append(stack.last)
            let edge = t.latex?.boxEdge ?? t.latex?.edge
            if edge == .start { stack.append(i) }
            if edge == .end { _ = stack.popLast() }
        }
        let x = pages[p.page].minX + p.x * zoom
        let y = pages[p.page].minY + p.y * zoom
        var score = CGFloat.greatestFiniteMagnitude
        var destination = range.location
        for (i, t) in tokens.enumerated() where cells[i].page == p.page && scope[i] == scope[origin] {
            guard t.latex == nil, t.block == nil, t.math == 0, t.length > 0,
                layout.tokens[i].range == t.range,
                t.start < range.location || t.start >= NSMaxRange(range)
            else { continue }
            let r = convertCell(cells[i])
            let after = !t.newline && x > r.midX
            let dx = (after ? r.maxX : r.minX) - x
            let dy = r.minY - y
            let distance = dx * dx + (twoColumns ? 4 : 32) * dy * dy
            if distance < score {
                score = distance
                destination = after ? t.end : t.start
            }
        }
        guard destination < range.location || destination > NSMaxRange(range) else { return false }
        let span = NSUnionRange(range, NSRange(location: destination, length: 0))
        let value = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        value.deleteCharacters(in: NSRange(location: range.location - span.location, length: range.length))
        let offset = destination < range.location ? 0 : value.length
        value.insert(replacement, at: offset)
        var selection = selectedRange()
        selection.location += span.location + offset - range.location
        replaceBoxText(span, value, selection: selection, name: "글자처럼 취급")
        return true
    }

    func toggleInline() {
        finishCell()
        window?.makeFirstResponder(self)
        if let k = selectedObject, let block = object, pages.indices.contains(cells[k].page) {
            let p = placement(k)
            let width =
                block.position == nil && block.photos.count == 1 ? cells[k].w * block.photos[0].width : p.width
            var updated = block
            updated.inlineWidth = block.inText ? nil : max(20, width)
            updated.position = block.inText ? bounded(p, source: blockFrame(k), photo: block.grid == nil) : nil
            if let place = block.position, reanchor(tokens[k].range, at: place, replacement: updated.string) {
                return
            }
            undoManager?.separateDocumentAction()
            replaceBlock(updated, at: selectedRange())
        } else if let pair = activeTextBox, let spec = boxSpec(pair),
            let rect = measuredBoxes().first(where: { $0.0.range == pair.range })?.1,
            let p = boxOrigin(pair, rect)
        {
            if treatsAsText {
                setBoxPlacement(pair, position: bounded(p, source: rect, photo: false))
            } else {
                if var edit = pair.start.style.frameEdit, let place = edit.position, let storage = textStorage {
                    edit.position = nil
                    edit.inlineWidth = spec.width
                    var style = pair.start.style
                    style.frameEdit = edit
                    let value = NSMutableAttributedString(
                        attributedString: storage.attributedSubstring(from: pair.range))
                    value.setAttributes(style.attrs, range: NSRange(location: 0, length: pair.start.length))
                    if reanchor(pair.range, at: place, replacement: value) { return }
                }
                setBoxPlacement(pair, position: nil, inlineWidth: spec.width)
            }
        }
    }

    func boxMoveEdges(_ rect: CGRect) -> [CGRect] {
        let a = rect.insetBy(dx: -3, dy: -3)
        return [
            CGRect(x: a.minX, y: a.minY, width: a.width, height: 6),
            CGRect(x: a.minX, y: a.maxY - 6, width: a.width, height: 6),
            CGRect(x: a.minX, y: a.minY, width: 6, height: a.height),
            CGRect(x: a.maxX - 6, y: a.minY, width: 6, height: a.height),
        ]
    }
}
extension Editor {
    @objc func toggleObjectFlow() {
        paper.toggleInline()
    }
    func boxPositionDialog() {
        guard let pair = paper.activeTextBox,
            let rect = paper.measuredBoxes().first(where: { $0.0.range == pair.range })?.1,
            var p = paper.boxOrigin(pair, rect),
            let input = fields(
                "글상자 위치", "용지 왼쪽 위를 기준으로 위치를 지정합니다. 글자처럼 취급이 해제됩니다.",
                [("페이지", String(p.page + 1)), ("가로 X (pt)", pageNumber(p.x)), ("세로 Y (pt)", pageNumber(p.y))])
        else { return }
        guard let page = Int(input[0]), (1...paper.pages.count + 1).contains(page),
            let x = Double(input[1]), let y = Double(input[2]), x.isFinite, y.isFinite
        else {
            showError(Problem("페이지와 가로·세로 위치를 숫자로 입력하세요."))
            return
        }
        p.page = page - 1
        p.x = x
        p.y = y
        paper.setBoxPlacement(pair, position: paper.bounded(p, source: rect, photo: false))
    }
}
