import Foundation

// A native environment keeps its own alignment, row and float rules. Its
// delimiters are separate tokens. Never collapse the body into a command.
extension TeX {
  var nativeRanges: [Int: Int] {
    var ranges = [Int: Int]()
    var through = -1
    let ends = tokens.environmentEnds()
    for i in tokens.indices where i > through {
      guard let end = ends[i], let tag = tokens[i].latex, Syntax.native.contains(tag.name) else { continue }
      ranges[i] = end
      through = end
    }
    return ranges
  }

  // The package owns the verbatim reader. Record each printed baseline
  // without inserting any commands into the code itself.
  var listingMarks: String {
    guard mapping, tokens.contains(where: { $0.latex?.literalListing == true }) else { return "" }
    return #"""
      \makeatletter
      \def\MuXCodeID{-1}
      \def\MuXCodeLine#1{%
        \ifnum\MuXCodeID>-1\relax
          \pdfsavepos
          \edef\MuXCodeWrite{\noexpand\write\MuXStream{L \MuXCodeID\space\noexpand\number\noexpand\MuXPage\space\noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number#1\space\number\ht\strutbox\space\number\dp\strutbox}}%
          \MuXCodeWrite
        \fi}
      \@ifundefined{lst@AddToHook}{}{\lst@AddToHook{EveryLine}{\MuXCodeLine{\lst@width}}}
      \def\MuXVerbatimMark{\MuXCodeLine{\fontdimen2\font}}
      \AddToHook{cmd/@verbatim/after}{\everypar\expandafter{\the\everypar\everypar{\MuXVerbatimMark}\MuXVerbatimMark}}
      \@ifundefined{FancyVerbFormatLine}{}{%
        \let\MuXOriginalVerbFormat\FancyVerbFormatLine
        \def\FancyVerbFormatLine#1{\MuXVerbatimMark\MuXOriginalVerbFormat{#1}}}
      \makeatother
      """# + "\n"
  }

  func nativeText(_ first: Int, _ last: Int, boundaries: [Int:Int]? = nil, font: FontLookup = { _ in "\\MuXFaceA" }) throws -> String {
    let ends = boundaries ?? tokens.environmentEnds()
    let raw = tokens[first...last].map(\.text).joined()
    try validateSource(raw)
    var result = ""
    if mapping && ["figure", "table", "algorithm", "tikzpicture", "picture"].contains(tokens[first].latex?.name ?? "") {
      result += flowAnchor(first)
    }
    var statements = [Int: Int]()
    var through = first-1
    for k in first...last where k > through {
      let t = tokens[k]
      if let syntax = t.latex, syntax.edge == .start, let stop = ends[k],
        syntax.literalListing || Syntax.formulaEnvironments.contains(syntax.name) || syntax.name == "pspicture" {
        let code = tokens[k...stop].map(\.text).joined()
        if syntax.literalListing {
          result += mapping ? "\\begingroup\\def\\MuXCodeID{\(k)}\n" + code + "\n\\endgroup\n" : code+"\n"
        } else {
          // Keep alignment tabs, scripts and row breaks intact, even inside
          // a table or float. Typesetters consume grammar, not editor runs.
          let wrap = Syntax.inner.contains(syntax.name)
          let formula = wrap ? "\\[" + code + "\\]" : code
          result += "\\begingroup"
          if mapping {
            result += flowAnchor(k)
            result += "\\everymath\\expandafter{\\the\\everymath\\MuXTraceRow{\(k)}}"
            result += "\\everydisplay\\expandafter{\\the\\everydisplay\\MuXTraceRow{\(k)}}"
          }
          if Syntax.displayedRows.contains(syntax.name) && !settings.classProfile.source.contains("\\allowdisplaybreaks") {
            result += "\\allowdisplaybreaks[1]"
          }
          result += formula
          if mapping { result += flowAnchor(stop) }
          result += "\\endgroup"
        }
        through = stop
        continue
      }
      guard t.style.valid else { throw Problem("지원하지 않는 서식입니다.") }
      if let block = t.block {
        guard block.valid else { throw Problem("환경 안의 개체를 확인하세요.") }
        let content: String
        if block.photos.count == 1, let photo = block.photos.first, photo.grid == nil,
          block.caption.isEmpty && photo.caption.isEmpty && block.labels.isEmpty {
          let img = "\\includegraphics[width=\(ratio(photo.width))\\linewidth,keepaspectratio]{\(photo.file)}"
          content = "\\MuXImage{\(k)}{0}{\(img)}"
        } else {
          content = try blockSource(block,k,font)
        }
        result += "\\FC{\(k)}{\(content)}"
        continue
      }
      if let path = t.latex?.drawing {
        if path.location == t.start { statements[path.location] = k }
        if mapping && t.text.last == ";" && ["draw", "fill", "filldraw", "path", "shade", "shadedraw"]
          .contains(t.latex!.name), let statement = statements[path.location] {
          result += String(t.text.dropLast()) + "\\pgfextra{\\MuXPathMark{\(statement)}};"
        } else { result += t.text }
      } else if mapping && t.latex?.name == "tikzpicture" && t.latex?.edge == .start {
        result += t.text + "\\MuXDiagram{}"
      } else if t.newline || t.space || ["&", "{", "}", "~"].contains(t.text) {
        result += t.text
      } else if t.math != 0
        || t.latex.map({
          Syntax.text.contains($0.name) || ["smallcaps", "LaTeX", "TeX", "ldots", "dots", "today"].contains($0.name)
        }) == true
      {
        result += mapping && t.latex?.name != "label" ? "\\FC{\(k)}{\(t.text)}" : t.text
      } else if t.latex != nil {
        result += t.text
      } else {
        var face = ""
        let s = t.style
        if !s.autoSize { face += "\\fontsize{\(s.size)}{\(Double(s.size)*1.3)}\\selectfont " }
        if !s.autoColor { face += "\\color[HTML]{\(s.color)}" }
        if t.korean ? s.koreanFace != nil : !s.autoFace {
          let name = Typeface(s, korean: t.korean).xeName
          face += "\\MuXSelect{\(k)native}{\(name)}{\(s.size)}"
        } else {
          if s.bold { face += "\\bfseries " }
          if s.italic { face += "\\itshape " }
        }
        var text = plain(t.text)
        if s.under { text = "\\underline{\(text)}" }
        if s.strike { text = "\\MuXStroke{\(text)}" }
        if !s.bg.isEmpty { text = "\\colorbox[HTML]{\(s.bg)}{\(text)}" }
        result +=
          mapping ? "\\FC{\(k)}{\(face)\(text)}" : (face.isEmpty ? text : "{\(face)\(text)}")
      }
    }
    return result
  }

  func mapNativeText(_ cells: inout [Cell?], lines: [Int: [Cell]]) {
    let ends = tokens.environmentEnds()
    for (start, marks) in lines {
      if let end = ends[start] {
        var row = 0
        var col = 0
        for k in (start + 1)..<end {
          let t = tokens[k]
          if k == start + 1 && t.newline { continue }
          if marks.indices.contains(row) {
            var c = marks[row]
            c.x += c.w * CGFloat(col)
            let count = t.text == "\t" ? 8 - col % 8 : (t.korean ? 2 : 1)
            c.w *= CGFloat(t.newline ? 0 : count)
            cells[k] = c
            col += count
          }
          if t.newline {
            row += 1
            col = 0
          }
        }
      }
    }
    for (start, end) in nativeRanges {
      // Glue, alignment tabs and non-printing commands have no ink.
      // Interpolate only these, never replace a measured glyph.
      var next: Cell?
      var right = [Int: Cell]()
      for k in (start...end).reversed() {
        if let c = cells[k], c.w > 0 { next = c } else if let next { right[k] = next }
      }
      // A pure graphic or a table containing only macros may have no
      // plain glyph. Keep its anchor as a fallback for the controls.
      let anchor = cells[start]
      if right[start] != nil { cells[start] = nil }
      var prev: Cell?
      for k in start...end {
        if let c = cells[k], c.w > 0 {
          prev = c
          continue
        }
        if cells[k] != nil { continue }
        let t = tokens[k]
        let following = right[k]
        let before =
          t.latex?.edge != .start && !["entry", "State", "Require"].contains(t.latex?.name ?? "")
        guard var cell = (before ? prev : following) ?? following ?? prev ?? anchor else {
          continue
        }
        if before, prev != nil { cell.x += cell.w }
        cell.w = 0
        if t.space, let r = following, cell.page == r.page && abs(cell.y - r.y) < 1 {
          cell.w = min(6, max(0, r.x - cell.x))
        }
        cells[k] = cell
      }
      // The text has its own click targets. Only the surrounding shape
      // should open the complete node command.
      for k in start...end where tokens[k].latex?.name == "node" {
        guard let range = tokens[k].latex?.drawing, range.location == tokens[k].start else { continue }
        var bounds = CGRect.null
        var page: Int?
        var i = k + 1
        while i < end && tokens[i].start < NSMaxRange(range) {
          if let c = cells[i], c.w > 0 {
            page = c.page
            bounds = bounds.union(c.rect)
          }
          i += 1
        }
        if let page {
          bounds = bounds.insetBy(dx: -4, dy: -3)
          cells[k] = Cell(page: page, x: bounds.minX, y: bounds.midY, w: bounds.width,
                          h: bounds.height/2, d: bounds.height/2)
        }
      }
    }
  }
}
