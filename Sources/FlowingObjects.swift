import Foundation

extension TeX {
    func flowingObject(_ b: Block, _ idx: Int, _ font: FontLookup, _ captionText: (Int) -> String) throws -> String
    {
        // The printable source may contain many pieces. One marker preserves
        // the logical object. Its PNGs are normal external assets.
        let width = ratio(b.inlineWidth!) + "bp"
        var out = "\\begingroup\\normalfont\\small "
        var end = ""
        let type = b.grid == nil ? "figure" : "table"
        if !b.caption.isEmpty || !b.label.isEmpty {
            end += "\\hbox{\\begin{minipage}{\\linewidth}\\centering\\normalfont\\small "
            if !b.caption.isEmpty {
                if let align = b.captionAlign(-1) {
                    end +=
                        "\\captionsetup{justification=\(PageFormat.capAlignments[align+1]),singlelinecheck=false}"
                }
                end += "\\captionof{\(type)}[]{\(captionText(-1))}"
            } else {
                end += "\\refstepcounter{\(type)}"
            }
            if !b.label.isEmpty { end += "\\label{\(b.label)}" }
            for name in b.aliases ?? [] { end += "\\label{\(name)}" }
            end += "\\end{minipage}}"
        }
        if b.grouped && !b.grids.isEmpty {
            return out + mixedFlow(b, idx, font, captionText, end, width) + "\\endgroup"
        }
        if let grid = b.grid {
            let frame =
                grid.hiddenRules?.isEmpty == false
                ? "#1" : "\\ifMuXFirst#1\\else\\vbox{\\hrule height.45pt\\kern-.45pt\\nointerlineskip#1}\\fi"
            out += "\\def\\MuXWrap#1{\(frame)}\\MuXBeginSplit{F \(idx)}{\(width)}{0pt}\\offinterlineskip%\n"
            var first = 0
            for r in grid.values.indices {
                guard !grid.merges.contains(where: { $0.r <= r && r < $0.bottom }) else { continue }
                if first != 0 { out += "\\penalty0\\relax " }
                out += "\\hbox{" + gridSource(grid, idx, font, rows: first..<(r + 1)) + "}%\n"
                first = r + 1
            }
            if !end.isEmpty { out += "\\nobreak " + end }
            out += "\\MuXFinishSplit "
        } else {
            var images = [String]()
            var subtitles = [String]()
            for (i, photo) in b.photos.enumerated() {
                let fraction = b.photos.count == 1 ? 1 : photo.width
                let size = ratio(fraction) + "\\linewidth"
                let scaled = ratio(fraction * photo.imageScale) + "\\linewidth"
                let image = "\\raisebox{-\\height}{\\includegraphics[width=\(scaled)]{\(photo.file)}}"
                images.append(photo.imageScale == 1 ? image : "\\makebox[\(size)][c]{\(image)}")
                if b.photos.count > 1 || !photo.caption.isEmpty {
                    let alignment = ["\\raggedright", "\\centering", "\\raggedleft", ""][b.captionAlign(i) ?? 1]
                    let refs = memberLabels(photo)
                    let letter = b.photos.count > 1 ? "(\(UnicodeScalar(97+i)!)) " : ""
                    subtitles.append(
                        "\\begin{minipage}[t]{\(size)}\\footnotesize\(alignment)\\leavevmode \(letter)\(refs)\\MuXSubtext{\(captionText(i))}\\end{minipage}"
                    )
                }
            }
            if !subtitles.isEmpty {
                end = "\\vskip3pt\\hbox to\\linewidth{" + subtitles.joined(separator: "\\hfill ") + "}" + end
            }
            out += "\\MuXFlowPicture{\(idx)}{\(width)}{" + images.joined(separator: "\\hfill ") + "}{" + end + "}"
        }
        return out + "\\endgroup"
    }
}

extension TeX {
    func memberLabels(_ p: FigurePart) -> String {
        let keys = [p.label].compactMap { $0 } + (p.aliases ?? [])
        return keys.isEmpty ? "" : "\\refstepcounter{MuXAnchor}" + keys.map { "\\label{\($0)}" }.joined()
    }

    // Small groups stay side by side. When the group cannot fit, TeX
    // stacks its components and breaks tables only between whole rows.
    func mixedFlow(
        _ b: Block, _ idx: Int, _ font: FontLookup, _ caption: (Int) -> String, _ end: String, _ width: String
    ) -> String {
        var row = [String]()
        var stack = [String]()
        for (j, p) in b.photos.enumerated() {
            let extent = ratio(p.width) + "\\linewidth"
            func part(_ code: String) -> String { "\\FC{M \(idx) \(j)}{\(code)}" }
            func center(_ code: String) -> String {
                "\\hbox to\\linewidth{\\hfil\\begin{minipage}{\(extent)}\\centering \(code)\\end{minipage}\\hfil}"
            }
            let text =
                "\\footnotesize\\centering\\leavevmode (\(UnicodeScalar(97+j)!)) \\MuXSubtext{\(caption(j))}"
            let label = memberLabels(p)
            let content: String
            var pieces = [String]()
            if let grid = p.grid {
                content = part(gridSource(grid, idx, font, member: j))
                var first = 0
                for r in grid.values.indices {
                    if grid.merges.contains(where: { $0.r <= r && r < $0.bottom }) { continue }
                    let line = gridSource(grid, idx, font, rows: first..<(r + 1), member: j)
                    pieces.append(center(part(line)))
                    first = r + 1
                }
            } else {
                let scale = p.innerImageWidth.map(ratio) ?? ""
                content = part(
                    "\\includegraphics[width=\(scale)\\linewidth,height=.62\\textheight,keepaspectratio]{\(p.file)}")
                pieces.append(center(content))
            }
            row.append(
                "\\begin{minipage}[t]{\(extent)}\\centering\\vspace{0pt}\(content)\\par\\smallskip \(text)\\end{minipage}"
            )
            stack.append(
                pieces.joined(separator: "\\penalty0\\relax ") + "\\nobreak\\vskip3pt" + center(label + text))
        }
        return """
            \\def\\MuXWrap#1{#1}\\MuXPad=0pt\\MuXRoom
            \\MuXBeginSplit{F \(idx)}{\(width)}{0pt}\\offinterlineskip
            \\setbox\\MuXBackup=\\hbox to\\linewidth{\(row.joined(separator:"\\hfill "))}%
            \\ifdim\\MuXExtent\\MuXBackup>\\MuXAvailable
            \(stack.joined(separator:"\\penalty0\\vskip8pt"))%
            \\else \(b.photos.map(memberLabels).joined())\\box\\MuXBackup\\fi
            \\nobreak \(end)\\MuXFinishSplit
            """
    }
}
