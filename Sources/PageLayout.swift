import AppKit

struct Placement: Codable, Hashable {
    var page: Int
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var reserve = true
    var valid: Bool {
        (0..<1000).contains(page) && (0...10000).contains(x) && (0...10000).contains(y)
            && (20...10000).contains(width)
    }
}

typealias FontLookup = (Token) -> String
extension TeX {
    func styledText(_ runs: [CellRun], font: FontLookup) -> String {
        var out = ""
        var frames = FrameWriter()
        for run in runs {
            out += frames.transition(run.style.frames)
            var part = ""
            let s = run.style
            if s.inlineMath == true, run.text.hasPrefix("$"), !run.text.hasPrefix("$$") {
                // Only a complete, validated inline formula can leave text
                // mode. A partially edited cell stays visible as plain text.
                var reader = TeXReader(run.text)
                if let formula = reader.formula(), reader.done, (try? validateSource(formula)) != nil {
                    var math = "{\\color[HTML]{\(s.color)}\(s.bold ? "\\boldmath" : "")\(formula)}"
                    if !s.autoSize { math = "{\\fontsize{\(s.size)}{\(Double(s.size)*1.35)}\\selectfont\(math)}" }
                    out += s.scopedText(math)
                    continue
                }
            }
            var seq = ""
            for ch in run.text {
                if ch.isNewline {
                    if !seq.isEmpty { part += "\\endgroup " }
                    part += "\\strut\\newline{}"
                    seq = ""
                    continue
                }
                let token = Token(text: String(ch), start: 0, length: 1, style: s)
                let code = font(token)
                if token.korean || token.space { part += "\\allowbreak{}" }
                if code != seq {
                    if !seq.isEmpty { part += "\\endgroup " }
                    part += "\\begingroup " + code + " "
                    seq = code
                }
                var value = token.space ? "\\kern.32em " : plain(token.text)
                if s.under { value = "\\underline{\(value)}" }
                if s.strike { value = "\\MuXStroke{\(value)}" }
                if !s.bg.isEmpty {
                    value = "\\colorbox[HTML]{\(s.bg)}{\\vrule height.87em depth.25em width0pt \(value)}"
                }
                part += "{\\color[HTML]{\(s.color)}\\vrule height.91em depth.29em width0pt \(value)}"
            }
            if !seq.isEmpty { part += "\\endgroup " }
            if !s.autoSize {
                part = "\\fontsize{\(s.size)}{\(Double(s.size)*1.35)}\\selectfont{\(part)}"
            }
            out += s.scopedText(part)
        }
        return out + frames.transition(nil)
    }
    func boxName(_ k: Int) -> String { "\\csname MuXSaved\(k)\\endcsname" }
    func placeBoxes(_ prepared: [(Int, Placement?, String)]) -> (String, String) {
        var setup = prepared.contains(where: { $0.1 != nil }) ? "\\newdimen\\MuXFitHeight\n" : ""
        var last = 0
        for (k, position, s) in prepared {
            let name = boxName(k)
            setup += "\\expandafter\\newbox\(name)\n\\expandafter\\setbox\(name)=\\hbox{\(s)}\n"
            if let p = position {
                last = max(last, p.page + 1)
                // Floating pieces return to a single object. Fit an oversized
                // object to the page without discarding its text or final rows.
                let y = ratio(p.y) + "bp"
                let origin = "\\csname MuXY\(k)\\endcsname"
                setup += """
                    \\expandafter\\edef\(origin){\\ifdim\\paperheight>\\dimexpr\(y)+2pt\\relax \(y)\\else 0pt\\fi}%
                    \\MuXFitHeight=\\dimexpr\\paperheight-\(origin)\\relax
                    \\ifdim\\dimexpr\\ht\(name)+\\dp\(name)\\relax>\\dimexpr\\MuXFitHeight+.1pt\\relax
                      \\advance\\MuXFitHeight by -1pt
                      \\ifdim\\dimexpr 1in+\\voffset+\\topmargin+\\headheight+\\headsep+\\textheight-\(origin)\\relax>60pt
                        \\MuXFitHeight=\\dimexpr 1in+\\voffset+\\topmargin+\\headheight+\\headsep+\\textheight-\(origin)-6pt\\relax
                      \\fi
                      \\expandafter\\setbox\(name)=\\hbox{\\FC{Z \(k)}{\\resizebox*{!}{\\MuXFitHeight}{\\copy\(name)}}}%
                    \\fi

                    """
                setup +=
                    "\\AddToHook{shipout/foreground}{\\ifnum\\ReadonlyShipoutCounter=\(p.page+1)\\relax\\put(0,0){\\kern\(ratio(p.x))bp\\raisebox{\\dimexpr-\(origin)-\\height\\relax}{\\copy\(name)}}\\fi}\n"
            }
        }
        let finish =
            last > 0
            ? "\\clearpage\\loop\\ifnum\\ReadonlyShipoutCounter<\(last)\\relax\\null\\thispagestyle{empty}\\newpage\\repeat\n"
            : ""
        return (setup, finish)
    }
}

extension Layout {
    // XeTeX reports savepos coordinates before the graphicx transformation.
    // Rebase all edit targets using the measured outside and inside baselines.
    mutating func fitPositions(_ fitted: [Int: Cell]) {
        let groups = BoxGroup.collect(tokens, tokens.indices.filter { tokens[$0].latex?.boxEdge != nil })
        for (k, target) in fitted {
            let before = textBoxes[k] ?? cells[k]
            guard before.w > 0, target.w > 0 else { continue }
            let scale = target.w / before.w
            func y(_ value: CGFloat) -> CGFloat { target.y + (value - before.y) * scale }
            func convert(_ c: Cell) -> Cell {
                Cell(
                    page: target.page, x: target.x + (c.x - before.x) * scale, y: y(c.y), w: c.w * scale,
                    h: c.h * scale, d: c.d * scale)
            }
            let end = groups.first(where: { $0.layers.first == k })?.pair.end.end ?? tokens[k].end
            var i = k
            while tokens.indices.contains(i), tokens[i].start < end {
                cells[i] = convert(cells[i])
                if let b = textBoxes[i] { textBoxes[i] = convert(b) }
                if let pieces = fragments[i] { fragments[i] = pieces.map(convert) }
                if let rows = tableRows[i] { tableRows[i] = rows.mapValues(convert) }
                if let rows = rowY[i] { rowY[i] = rows.mapValues(y) }
                if let images = imageCells[i] { imageCells[i] = images.mapValues(convert) }
                if let captions = captionBaselines[i] { captionBaselines[i] = captions.mapValues { $0.map(y) } }
                i += 1
            }
        }
    }
}
