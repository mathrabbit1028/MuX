import AppKit

extension Style {
    static func caption(_ sub: Bool) -> Style {
        var style = Style.body
        style.align = 1
        style.size = sub ? 9 : 10
        return style
    }
}

extension Block {
    // The primary caption uses -1. Each photograph has its own zero-based index.
    func captionPieces(_ sub: Int) -> [CellRun] {
        let string = sub < 0 ? caption : photos[sub].caption
        let runs = sub < 0 ? captionRuns : photos[sub].captionRuns
        if let runs, !runs.isEmpty, runs.map(\.text).joined() == string { return runs }
        return [CellRun(text: string, style: .caption(sub >= 0))]
    }
    mutating func setCaption(_ runs: [CellRun], _ sub: Int) {
        let value = runs.map(\.text).joined()
        if sub < 0 {
            caption = value
            captionRuns = value.isEmpty ? nil : runs
        } else if photos.indices.contains(sub) {
            photos[sub].caption = value
            photos[sub].captionRuns = value.isEmpty ? nil : runs
        }
    }
    func captionAlign(_ sub: Int) -> Int? {
        guard let s = captionPieces(sub).first?.style, s.captionAlignment == true else { return nil }
        return s.align
    }
}

extension Paper {
    func captionTargets(_ k: Int) -> [(Int, CGRect)] {
        guard cells.indices.contains(k), pages.indices.contains(cells[k].page), let b = tokens[k].block,
            let points = matchingLayout(k)?.captionBaselines[k]
        else { return [] }

        var targets = [(Int, CGRect)]()
        for sub in [-1] + Array(b.photos.indices) {
            guard let marks = points[sub], let first = marks.min(), let last = marks.max() else { continue }
            let page = layoutPDF?.captionPages[k]?[sub] ?? cells[k].page
            guard pages.indices.contains(page) else { continue }
            let pageY = pages[page].minY
            let frame =
                sub == -1 ? convertCell(layoutPDF?.fragments[k]?.last ?? cells[k]) : pictureRect(k, sub) ?? .zero
            let height = CGFloat(b.captionPieces(sub).map { $0.style.size }.max() ?? 10)
            let top = pageY + (first - max(11, height)) * zoom
            let bottom = pageY + (last + max(4, height * 0.33)) * zoom
            targets.append((sub, CGRect(x: frame.minX, y: top, width: frame.width, height: bottom - top)))
        }
        return targets
    }
    func startCaption(_ sub: Int) {
        finishCell()
        guard let k = selectedObject, cells.indices.contains(k), let b = object,
            sub == -1 || b.photos.indices.contains(sub)
        else { return }
        let area = convertCell(cells[k])
        let frame =
            captionTargets(k).first(where: { $0.0 == sub })?.1
            ?? CGRect(x: area.minX, y: area.maxY, width: area.width, height: 18 * zoom)
        let width = min(max(170, frame.width), bounds.width - 16)
        let box = CGRect(
            x: max(5, min(bounds.width - width - 5, frame.midX - width / 2)),
            y: max(0, min(bounds.height - 46, frame.minY - 6)), width: width, height: max(42, frame.height + 12))
        let field = inputField(box)
        field.captionIndex = sub
        if sub == -1 { field.captionDefaults = captionDefaults }
        let pieces = b.captionPieces(sub)
        let target = tokens[k].range
        field.onFinish = { [weak self] runs in
            guard let self, let runs, self.selectedRange() == target, runs != pieces,
                !(runs.isEmpty && pieces.first?.text.isEmpty == true)
            else { return }
            self.changeBlock { $0.setCaption(runs, sub) }
        }
        if sub >= 0 { photoIndex = sub }
        mount(field, runs: pieces, fallback: .caption(sub >= 0), selectAll: true)
        scrollToVisible(box.insetBy(dx: 0, dy: -12))
        needsDisplay = true
    }
}
