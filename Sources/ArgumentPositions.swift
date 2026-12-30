import PDFKit

extension Token {
  // Package-generated titles and keys. Read only literal text without
  // guessing a macro expansion or consuming adjacent prose.
  var printedArgument: String? {
    guard let s = latex, s.edge != .end else { return nil }
    var r = TeXReader(text)
    let cmd = r.command()
    let arg: String?
    if cmd == "begin", ["rubric", "frame", "block", "exampleblock", "alertblock"].contains(s.name) {
      _ = r.group()
      _ = r.group(true)
      arg = r.group()
    } else if cmd == "entry" || cmd == "item" {
      r.take("*")
      arg = r.group(true)
    } else if ["caption", "frametitle", "subrubric", "chapter", "part", "footnote", "footnotetext",
               "marginpar", "section", "subsection", "subsubsection", "paragraph"].contains(cmd) {
      r.take("*")
      _ = r.group(true)
      arg = r.group()
    } else {
      return nil
    }
    guard let arg else { return nil }
    let value = arg.prefix { !"\\{}$".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "--", with: "–")
    return value.isEmpty ? nil : value
  }
}

extension Layout {
  // Printed rubric titles, entry dates and captions share a source range
  // with their gutter markers.
  mutating func locateArguments() {
    let labels = tokens.indices.filter {
      (cells[$0].w == 0 || Syntax.headings.contains(tokens[$0].latex?.name ?? ""))
        && tokens[$0].printedArgument != nil
    }
    guard !labels.isEmpty, let document = PDFDocument(data: data) else { return }
    var printed = [Int: NSString]()
    let frames = tokens.indices.filter {
      tokens[$0].latex?.edge == .start && tokens[$0].latex?.name == "frame"
    }
    for i in labels {
      guard let key = tokens[i].printedArgument else { continue }
      let anchor = cells[i]
      let frame = tokens[i].latex?.name == "frame"
      var best: (Cell, CGFloat)?
      // A title-only frame may have its nearest source glyph one slide away.
      let expected = frames.firstIndex(of: i) ?? anchor.page
      var candidates = [anchor.page]
      if frame {
        // Beamer can insert a contents slide for each section.
        candidates = Array(Set([expected, anchor.page, anchor.page - 1, anchor.page + 1])).sorted()
      }
      for no in candidates {
        guard sizes.indices.contains(no), let page = document.page(at: no) else { continue }
        if printed[no] == nil { printed[no] = (page.string ?? "") as NSString }
        guard let string = printed[no] else { continue }
        var cursor = 0
        for _ in 0..<32 {
          let r = string.range(
            of: key, options: .caseInsensitive,
            range: NSRange(location: cursor, length: string.length - cursor))
          guard r.location != NSNotFound else { break }
          cursor = NSMaxRange(r)
          guard let selection = page.selection(for: r) else { continue }
          let rect = selection.bounds(for: page)
          guard rect.width > 0, rect.height > 0, rect.height < 50 else { continue }
          let y = sizes[no].height - rect.maxY + rect.height * 0.8
          let score = frame ? y + (no == expected ? 0 : 40) : abs(anchor.y - y)
          let maxDistance: CGFloat = ["footnote","footnotetext"].contains(tokens[i].latex?.name ?? "") ? sizes[no].height : 125
          guard score < (best?.1 ?? maxDistance) else { continue }
          let cell = Cell(
            page: no, x: rect.minX, y: y, w: rect.width, h: rect.height * 0.8, d: rect.height * 0.2)
          best = (cell, score)
        }
      }
      guard let cell = best?.0 else { continue }
      // The minipage of a section heading spans the column. For a simple
      // single-line title, end the caret range at the printed title instead.
      if anchor.w > 0, let tag = tokens[i].latex, Syntax.headings.contains(tag.name) {
        if tokens[i].text.hasSuffix("{" + key + "}"), cell.page == anchor.page,
           anchor.rect.insetBy(dx: -1, dy: -2).contains(CGPoint(x:cell.rect.midX, y:cell.rect.midY)),
           cell.rect.maxX <= anchor.rect.maxX, cell.h + cell.d < 1.5 * CGFloat(tokens[i].style.size) + 8 {
          cells[i].w = cell.rect.maxX - anchor.x
        }
        continue
      }
      // Never steal a click from an ordinary word with the same spelling.
      let midpoint = CGPoint(x: cell.rect.midX, y: cell.rect.midY)
      if cells.contains(where: { $0.page == cell.page && $0.w > 0 && $0.rect.contains(midpoint) }) {
        continue
      }
      cells[i] = cell
    }
  }
}
