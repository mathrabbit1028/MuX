import Foundation

// One visible header/footer at a time. Ranges use TeXReader's Character
// offsets, so Unicode in a title or comment never shifts another field.
struct PageBand {
    struct Slot {
        var tex = ""
        var range: Range<Int>?
    }
    let source: String
    let exam: Bool
    let page: Int
    let footer: Bool
    let twoSided: Bool
    var slots = [Slot(), Slot(), Slot()]
    var pageStyle = "plain"
    var hasFancy = false
    var examCommand: String { (page == 0 ? "firstpage" : "running") + (footer ? "footer" : "header") }
    var title: String {
        let scope = exam ? (page == 0 ? "첫 쪽" : "둘째 쪽부터") : (twoSided ? (page % 2 == 0 ? "홀수 쪽" : "짝수 쪽") : "모든 쪽")
        return scope + "  ·  " + (footer ? "꼬리말" : "머리말")
    }
    init(_ settings: Settings, page: Int, footer: Bool, twoSided: Bool) {
        self.page = page
        self.footer = footer
        self.twoSided = twoSided
        source = settings.classProfile.source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
            of: "\r", with: "\n")
        exam = settings.cls == "exam" || settings.classProfile.declarations().exam
        hasFancy = settings.packages.contains("fancyhdr")
        let original = Array(source)
        var r = TeXReader(Preamble.masked(source))
        func read(_ optional: Bool = false) -> Slot? {
            guard let s = r.group(optional) else { return nil }
            let range = (r.i - 1 - s.count)..<(r.i - 1)
            return Slot(tex: String(original[range]), range: range)
        }
        let side = footer ? "foot" : "head"
        let shared = footer ? "footer" : "header"
        let short = ["l", "c", "r"].map { $0 + side }
        if !exam && footer { slots[1].tex = #"\thepage"# }
        if exam {
            pageStyle = "headandfoot"
            if footer && page > 0 { slots[1].tex = #"Page \thepage"# }
        }
        while !r.done {
            if r.here == "{", r.group() != nil { continue }
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let name = r.command()
            if name == "pagestyle", let value = read() {
                pageStyle = value.tex.trimmedTeX
                continue
            }
            if exam && (name == shared || name == examCommand) {
                guard let left = read(), let center = read(), let right = read() else { continue }
                slots = [left, center, right]
                if name == shared { for i in slots.indices { slots[i].range = nil } }
            } else if let i = short.firstIndex(of: name) {
                let alt = read(true)
                guard let regular = read() else { continue }
                slots[i] =
                    ((exam && page == 0) || (!exam && twoSided && page % 2 == 1)) ? (alt ?? regular) : regular
                if alt == nil && (exam || twoSided) { slots[i].range = nil }
            } else if !exam && (name == "fancy" + side || name == "fancyhf") {
                let spec = read(true)?.tex.uppercased() ?? ""
                guard let value = read() else { continue }
                let targets = spec.components(separatedBy: ",")
                for (i, letter) in Array("LCR").enumerated() {
                    let selected = targets.contains { part in
                        if part.contains(footer ? "H" : "F") && !part.contains(footer ? "F" : "H") { return false }
                        if part.contains(page % 2 == 0 ? "E" : "O") && !part.contains(page % 2 == 0 ? "O" : "E") {
                            return false
                        }
                        return part.contains(letter) || !part.contains(where: { "LCR".contains($0) })
                    }
                    if selected {
                        slots[i] = value
                        if name == "fancyhf" || targets.count != 1 || !spec.contains(letter)
                            || (twoSided && !spec.contains("E") && !spec.contains("O"))
                        {
                            slots[i].range = nil
                        }
                    }
                }
            }
        }
        if !exam && pageStyle != "fancy" {
            slots = [Slot(), Slot(), Slot()]
            if footer && pageStyle != "empty" { slots[1].tex = #"\thepage"# }
        } else if exam && (pageStyle == "empty" || pageStyle == (footer ? "head" : "foot")) {
            slots = [Slot(), Slot(), Slot()]
        }
    }
    func updating(_ values: [String]) throws -> String {
        let changed = slots.indices.filter { slots[$0].tex != values[$0] }
        guard !changed.isEmpty else { return source }
        var chars = Array(source)
        var extra = [String]()
        if exam {
            if pageStyle == "empty" {
                extra.append(footer ? "\\pagestyle{foot}" : "\\pagestyle{head}")
            } else if pageStyle == (footer ? "head" : "foot") || pageStyle == "plain" {
                extra.append("\\pagestyle{headandfoot}")
            }
            if changed.contains(where: { slots[$0].range == nil }) {
                extra.append("\\" + examCommand + values.map { "{" + $0 + "}" }.joined())
                return source + "\n" + extra.joined(separator: "\n") + "\n"
            }
        } else if pageStyle != "fancy" {
            extra += [
                "\\pagestyle{fancy}", "\\fancyhf{}", "\\renewcommand{\\headrulewidth}{0pt}",
                "\\renewcommand{\\footrulewidth}{0pt}",
            ]
            if pageStyle != "empty" && !(footer && changed.contains(1)) {
                extra.append("\\fancyfoot[C]{\\thepage}")
            }
        }
        let edits = changed.compactMap { i -> (Range<Int>, String)? in
            if let range = slots[i].range { return (range, values[i]) }
            let pos = ["L", "C", "R"][i] + (twoSided ? (page % 2 == 0 ? "O" : "E") : "")
            extra.append("\\fancy" + (footer ? "foot" : "head") + "[\(pos)]{" + values[i] + "}")
            return nil
        }
        for (range, text) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            chars.replaceSubrange(range, with: text)
        }
        var result = String(chars)
        if !exam && !hasFancy {
            result = try Preamble(result).setting("fancyhdr.sty", options: "").text
        }
        return result + (extra.isEmpty ? "" : "\n" + extra.joined(separator: "\n") + "\n")
    }
}

// Baselines in PDF points, measured by the active class.
struct BandMetrics {
    var headSep: Double = 23
    var footSkip: Double = 30
    var fontSize: Double = 11
    var evenLeft: Double = 0
    var twoSided = false
    init() {}
    init(_ numbers: [Int]) {
        guard numbers.count == 5 else { return }
        func pt(_ i: Int) -> Double { Double(numbers[i]) / 65536 / 1.00375 }
        headSep = pt(0)
        footSkip = pt(1)
        fontSize = max(6, min(48, pt(2)))
        evenLeft = pt(3)
        twoSided = numbers[4] == 1
    }
}
