import AppKit

// The attachment owns its bytes and editable fields. The margin shows a
// projection of those fields, so resizing, grouping and undo need no string sync.
struct ObjectCommand: Equatable {
    enum Kind: Equatable {
        case figure, subfigure, tabular, graphic, caption
        case label(Int)
    }
    let kind: Kind
    var part = -1
    var end = false

    var environment: String? {
        switch kind {
        case .figure: return "figure"
        case .subfigure: return "subfigure"
        case .tabular: return "tabular"
        default: return nil
        }
    }
    var title: String {
        let name: String
        if let environment {
            name = (end ? "환경 끝  " : "환경 시작  ") + environment
        } else {
            switch kind {
            case .graphic: name = "\\includegraphics"
            case .caption: name = "\\caption"
            default: name = "\\label"
            }
        }
        return part >= 0 && kind != .graphic ? name + " \(part+1)" : name
    }

    static func all(_ block: Block) -> [ObjectCommand] {
        var result = [ObjectCommand]()
        func metadata(_ i: Int, _ caption: String, _ label: String?, _ aliases: [String]?) {
            if !caption.isEmpty { result.append(Self(kind: .caption, part: i)) }
            if let label, !label.isEmpty { result.append(Self(kind: .label(-1), part: i)) }
            for index in (aliases ?? []).indices { result.append(Self(kind: .label(index), part: i)) }
        }
        func table(_ part: Int) {
            result.append(Self(kind: .tabular, part: part))
            result.append(Self(kind: .tabular, part: part, end: true))
        }
        if block.isFloat { result.append(Self(kind: .figure)) }
        if block.grid != nil { table(-1) }
        for (i, p) in block.photos.enumerated() {
            if block.grouped { result.append(Self(kind: .subfigure, part: i)) }
            if p.grid != nil { table(i) } else { result.append(Self(kind: .graphic, part: i)) }
            metadata(i, p.caption, p.label, p.aliases)
            if block.grouped { result.append(Self(kind: .subfigure, part: i, end: true)) }
        }
        metadata(-1, block.caption, block.label, block.aliases)
        if block.isFloat { result.append(Self(kind: .figure, end: true)) }
        return result
    }

    func source(in b: Block) -> String {
        func length(_ x: Double) -> String {
            String(format: "%.6g", locale: Locale(identifier: "en_US_POSIX"), x) + "\\linewidth"
        }
        let photo = b.photos.indices.contains(part) ? b.photos[part] : nil
        switch kind {
        case .figure: return "\\begin{figure}[\(b.floatOptions)]"
        case .subfigure: return "\\begin{subfigure}[\(photo?.subfigureAlignment ?? "t")]{\(length(photo?.width ?? 1))}"
        case .tabular:
            guard let g = photo?.grid ?? b.grid else { return "" }
            var columns = ""
            for c in g.widths.indices {
                if g.vertical(0, c) { columns += "|" }
                switch g.decoration(0, c).style.align {
                case 1: columns += ">{\\centering\\arraybackslash}"
                case 2: columns += ">{\\raggedleft\\arraybackslash}"
                default: break
                }
                columns += "p{\(length(g.widths[c]))}"
            }
            if g.vertical(0, g.widths.count) { columns += "|" }
            return "\\begin{tabular}{\(columns)}"
        case .graphic:
            guard let p = photo else { return "" }
            return "\\includegraphics[width=\(length(b.grouped ? p.imageScale : p.width))]{\(p.file)}"
        case .caption:
            let text = b.captionPieces(part).map { run -> String in
                if run.style.inlineMath == true { return run.text }
                var value = run.text.map { c in
                    if "&%$#_{}".contains(c) { return "\\" + String(c) }
                    return c.isNewline ? "\\newline{}" : String(c)
                }.joined()
                if run.style.bold { value = "\\textbf{\(value)}" }
                if run.style.italic { value = "\\textit{\(value)}" }
                if run.style.under { value = "\\underline{\(value)}" }
                return value
            }.joined()
            return "\\caption{\(text)}"
        case .label(let alias):
            let labels = part < 0 ? b.aliases : photo?.aliases
            let label = alias < 0 ? (part < 0 ? b.label : photo?.label ?? "") : (labels ?? [])[alias]
            return "\\label{\(label)}"
        }
    }

    func replacing(_ source: String, in original: Block, project: URL?) -> Block? {
        let text = source.trimmedTeX
        if text == self.source(in: original) { return original }
        var b = original
        var r = TeXReader(text)
        let cmd = r.command()
        let reader = TeXImport(fragmentWith: Declarations(), project: project)
        if let env = environment {
            guard cmd == "begin", r.group() == env else { return nil }
        }
        switch kind {
        case .figure:
            let spec = r.group(true)?.filter { !$0.isWhitespace }
            guard spec.map(Block.validFloat) ?? true else { return nil }
            b.floatSpec = spec
        case .subfigure:
            let align = r.group(true) ?? "t"
            guard let raw = r.group(), let width = ColumnSpec.dimension(raw), (0.08...1).contains(width) else {
                return nil
            }
            b.photos[part].subfigureAlignment = align
            if b.photos.count == 1 { b.photos[part].width = width } else { b.resize(part, width) }
        case .tabular:
            guard var grid = part < 0 ? b.grid : b.photos[part].grid,
                let raw = r.group(), let spec = ColumnSpec(raw)
            else { return nil }
            guard spec.apply(to: &grid, preservingCells: true) else { return nil }
            if part < 0 { b.grid = grid } else { b.photos[part].grid = grid }
        case .graphic:
            let existing = b.photos[part]
            guard cmd == "includegraphics",
                let p = reader.readGraphic(
                    &r, images: [existing.file: existing], defaultWidth: b.grouped ? 1 : existing.width)
            else { return nil }
            b.photos[part].png = p.png
            b.photos[part].id = p.id
            if !b.grouped {
                b.photos[part].width = p.width
            } else {
                b.photos[part].innerImageWidth = p.width == 1 ? nil : p.width
                b.photos[part].originalWidth = p.width
            }
        case .caption:
            guard cmd == "caption", let raw = r.group() else { return nil }
            let pieces = reader.inline(raw, .caption(part >= 0))
            guard reader.warnings.isEmpty else { return nil }
            b.setCaption(pieces, part)
        case .label(let alias):
            guard cmd == "label", let key = r.group(), validLabel(key) else { return nil }
            if alias < 0 {
                if part < 0 { b.label = key } else { b.photos[part].label = key }
            } else if part < 0 {
                b.aliases?[alias] = key
            } else {
                b.photos[part].aliases?[alias] = key
            }
        }
        return r.done && b.valid ? b : nil
    }
}

extension Editor {
    func editObjectCommand(_ command: ObjectCommand, at range: NSRange) {
        guard let b = paper.object, paper.selectedRange() == range else { return }
        let dialog = NSAlert()
        dialog.messageText = command.environment == nil ? "LaTeX 명령 편집" : "환경 편집"
        switch command.kind {
        case .tabular:
            dialog.informativeText = "열 수를 유지하며 정렬(l, c, r), 너비(p)와 세로선(|)을 바꿀 수 있습니다. 셀 내용은 표에서 편집하세요."
        case .graphic:
            dialog.informativeText = "width와 그림 파일을 편집하세요. 그림 교체는 문서 폴더의 상대 경로나 도구 막대를 이용하세요."
        case .figure:
            dialog.informativeText = "배치 옵션을 지정하세요. 그림·표와 캡션은 유지됩니다."
        default: dialog.informativeText = "명령과 인수를 함께 편집하세요. 같은 개체의 도구 막대에도 반영됩니다."
        }
        let (scroll, field) = codeEditor(command.source(in: b), width: 520, height: 112)
        field.identifier = NSUserInterfaceItemIdentifier("MuXCommand")
        dialog.accessoryView = scroll
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle: "적용")
        dialog.addButton(withTitle: "취소")
        while dialog.runModal() == .alertFirstButtonReturn {
            guard paper.selectedRange() == range, paper.object == b else { return }
            if let changed = command.replacing(field.string, in: b, project: paper.projectFolder?()) {
                if changed != b { paper.replaceBlock(changed, at: range) }
                break
            }
            dialog.informativeText = "이 개체에 적용할 수 없습니다. 명령과 인수, 열 개수 또는 파일 경로를 확인하세요."
        }
        window.makeFirstResponder(paper)
    }
}
