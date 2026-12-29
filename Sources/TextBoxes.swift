import AppKit

struct BoxSpec {
    var width: CGFloat = 235
    var height: CGFloat = 62
    var line: CGFloat = 0.7
    var color = "263D44"
    init() {}
    init?(_ source: String) {
        var r = TeXReader(source)
        guard r.command() == "MuXTextBox", let w = Double(r.group() ?? ""), let h = Double(r.group() ?? ""),
            let l = Double(r.group() ?? ""), let c = r.group(), (28...2000).contains(w), (12...2000).contains(h),
            (0...12).contains(l), c.range(of: "^[A-Fa-f0-9]{6}$", options: .regularExpression) != nil
        else { return nil }
        width = w
        height = h
        line = l
        color = c
    }
    var prefix: String { "\\MuXTextBox{\(Int(width))}{\(Int(height))}{\(line)}{\(color)}{" }
}

struct BoxResize {
    let pair: EnvironmentPair
    let start: CGPoint
    let original: CGRect
    let initial: BoxSpec
    var proposed: BoxSpec
    var preview: CGRect
}

extension Paper {
    var activeTextBox: EnvironmentPair? {
        let r = selectedRange()
        return boxGroups.last {
            $0.pair.start.end <= r.location && $0.pair.end.start >= NSMaxRange(r)
        }?.pair
    }
    func measuredBoxes() -> [(EnvironmentPair, CGRect)] {
        guard let pdf = layoutPDF, !pdf.textBoxes.isEmpty else { return [] }
        return boxGroups.reversed().flatMap { group -> [(EnvironmentPair, CGRect)] in
            let i = group.layers[0]
            guard pdf.tokens.indices.contains(i), tokens[i].text == pdf.tokens[i].text, let cell = pdf.textBoxes[i]
            else { return [] }
            return (pdf.fragments[i] ?? [cell]).map { (group.pair, convertCell($0)) }
        }
    }
    func drawTextBox() {
        guard let pair = activeTextBox else { return }
        if let drag = boxMove, let target = drag.target,
            drawPlacement(target, from: drag.frame, page: drag.origin.page, photo: false)
        {
            return
        }
        for (owner, rect) in measuredBoxes() where pair.range == owner.range {
            drawBoxHandles(rect)
        }
    }
    private func drawBoxHandles(_ rect: CGRect) {
        let box = boxResize?.original == rect ? (boxResize?.preview ?? rect) : rect
        drawGrip(box)
        accentInk.setStroke()
        let border = NSBezierPath(rect: box.insetBy(dx: -2, dy: -2))
        border.setLineDash([4, 3], count: 2, phase: 0)
        border.stroke()
        let knob = NSBezierPath(roundedRect: handle(box), xRadius: 3, yRadius: 3)
        accentInk.setFill()
        knob.fill()
        NSColor.white.setStroke()
        knob.stroke()
        if let drag = boxResize {
            hint("\(Int(drag.proposed.width)) × \(Int(drag.proposed.height)) pt", x: box.maxX, y: box.maxY)
        }
    }
    func textBoxMouse(_ point: CGPoint, _ event: NSEvent) -> Bool {
        for (pair, rect) in measuredBoxes() where rect.insetBy(dx: -8, dy: -8).contains(point) {
            if handle(rect).insetBy(dx: -3, dy: -3).contains(point), let spec = boxSpec(pair) {
                if activeTextBox?.start.range != pair.start.range {
                    moveTo(boxGroup(pair)?.body.location ?? pair.start.end)
                }
                boxResize = BoxResize(
                    pair: pair, start: point, original: rect, initial: spec, proposed: spec, preview: rect)
                return true
            }
            if boxMoveEdges(rect).contains(where: { $0.contains(point) })
                || (rect.contains(point) && event.modifierFlags.contains(.option))
            {
                startBoxMove(point, pair, rect)
                return true
            }
            guard rect.contains(point) else { continue }
            let (_, i) = hit(point)
            if tokens.indices.contains(i), tokens[i].start >= pair.start.end && tokens[i].start < pair.end.start {
                return false
            }
            let body = boxGroup(pair)?.body ?? pair.range
            moveTo(
                point.y < rect.midY ? body.location : NSMaxRange(body), extend: event.modifierFlags.contains(.shift)
            )
            return true
        }
        return false
    }
    func resizeBox(to point: CGPoint) {
        guard var drag = boxResize else { return }
        let dx = ((point.x - drag.start.x) / zoom).rounded()
        let dy = ((point.y - drag.start.y) / zoom).rounded()
        drag.proposed.width = min(2000, max(28, drag.initial.width + dx))
        drag.proposed.height = min(2000, max(12, drag.initial.height + dy))
        drag.preview.size = CGSize(
            width: drag.original.width + (drag.proposed.width - drag.initial.width) * zoom,
            height: drag.original.height + (drag.proposed.height - drag.initial.height) * zoom)
        boxResize = drag
        needsDisplay = true
    }
    func replaceBoxText(_ r: NSRange, _ value: NSAttributedString, selection: NSRange, name: String) {
        guard let storage = textStorage, NSMaxRange(r) <= storage.length else { return }
        window?.makeFirstResponder(self)
        breakUndoCoalescing()
        undoManager?.separateDocumentAction()
        guard shouldChangeText(in: r, replacementString: value.string) else { return }
        storage.replaceCharacters(in: r, with: value)
        anchor = selection.location
        setSelectedRange(selection)
        didChangeText()
        breakUndoCoalescing()
        undoManager?.setActionName(name)
        self.selection()
    }
    func updateBox(_ pair: EnvironmentPair, _ next: BoxSpec, layer: Int = 0) {
        guard pair.start.text != next.prefix, activeTextBox?.start.range == pair.start.range else { return }
        if pair.start.latex?.name != "MuXTextBox" {
            guard let group = boxGroup(pair) else { return }
            editImportedBox(group, next, layer: layer)
            return
        }
        var r = selectedRange()
        r.location += next.prefix.utf16.count - pair.start.length
        replaceBoxText(
            pair.start.range, NSAttributedString(string: next.prefix, attributes: pair.start.style.attrs),
            selection: r, name: "글상자 설정")
    }
    func unwrapBox() {
        guard let pair = activeTextBox, let storage = textStorage else { return }
        let body =
            boxGroup(pair)?.body ?? NSRange(location: pair.start.end, length: pair.end.start - pair.start.end)
        let content = storage.attributedSubstring(from: body)
        replaceBoxText(
            pair.range, content, selection: NSRange(location: pair.start.start, length: content.length),
            name: "글상자 해제")
    }
    func deleteBox() {
        guard let pair = activeTextBox else { return }
        replaceBoxText(
            pair.range, NSAttributedString(string: ""), selection: NSRange(location: pair.start.start, length: 0),
            name: "글상자 삭제")
    }
}

extension Editor {
    @objc func insertTextBox() {
        paper.finishCell()
        guard let store = paper.textStorage else { return }
        let r = paper.selectedRange()
        guard
            !paper.tokens.contains(where: {
                NSIntersectionRange($0.range, r).length > 0 && ($0.block != nil || $0.latex?.flow == true)
            })
        else {
            showError(Problem("한 글상자 안에 넣을 본문만 선택해 주세요."))
            return
        }
        var spec = BoxSpec()
        if let metrics = paper.layoutPDF?.metrics {
            let available =
                (metrics.width - metrics.left - metrics.right - metrics.gap * Double(metrics.columns - 1)) * 72
                / 25.4 / Double(metrics.columns)
            spec.width = min(spec.width, max(28, available - 35))
        }
        let attrs = paper.active.attrs
        let body =
            r.length == 0
            ? NSAttributedString(string: "내용을 입력하세요", attributes: attrs) : store.attributedSubstring(from: r)
        let frame = NSMutableAttributedString(string: spec.prefix, attributes: attrs)
        let selected = NSRange(location: r.location + frame.length, length: body.length)
        frame.append(body)
        frame.append(NSAttributedString(string: "}", attributes: attrs))
        paper.replaceBoxText(r, frame, selection: selected, name: "글상자 삽입")
    }
    func modifyBox(layer: Int = 0, _ change: (inout BoxSpec) -> Void) {
        guard let pair = paper.activeTextBox, var spec = paper.boxSpec(pair, layer: layer) else { return }
        change(&spec)
        paper.updateBox(pair, spec, layer: layer)
    }
    func boxSizeDialog() {
        guard let pair = paper.activeTextBox, let spec = paper.boxSpec(pair),
            let input = fields(
                "글상자 크기", "글상자의 안쪽 크기를 입력하세요. 글이 많아지면 높이가 자동으로 늘어납니다.",
                [("너비 (pt)", String(Int(spec.width))), ("최소 높이 (pt)", String(Int(spec.height)))])
        else { return }
        guard let w = Int(input[0]), let h = Int(input[1]), (28...2000).contains(w), (12...2000).contains(h) else {
            showError(Problem("너비 28~2000 pt, 최소 높이 12~2000 pt 범위에서 정수로 입력하세요."))
            return
        }
        modifyBox {
            $0.width = CGFloat(w)
            $0.height = CGFloat(h)
        }
    }
    func showBoxBorders() {
        boxBorderMenu().popUp(positioning: nil, at: .zero, in: contextTools.viewWithTag(406))
    }
}
