import AppKit

// Only consume complete formatting groups. Unknown commands, formulas,
// comments, labels, and environments stay in the raw editor.
enum RichCommand {
    static let names: Set<String> = ["textbf", "textit", "emph", "texttt", "underline", "uline", "sout"]
    static func read(_ raw: String, base: Style, custom: Declarations) -> NSAttributedString? {
        var reader = TeXReader(raw)
        let result = NSMutableAttributedString()
        func group(_ name: String, _ parent: Style, depth: Int) -> Bool {
            guard depth < 32, names.contains(name), custom.commands[name] == nil else { return false }
            reader.spaces()
            guard reader.take("{") else { return false }
            let start = result.length
            var style = parent
            switch name {
            case "textbf": style.bold = true
            case "textit": style.italic = true
            case "emph": style.italic.toggle()
            case "texttt": style.setCode(true)
            case "sout": style.strike = true
            default: style.under = true
            }
            var buffer = ""
            func flush() {
                if buffer.isEmpty { return }
                result.append(NSAttributedString(string: buffer, attributes: style.attrs))
                buffer = ""
            }
            while let ch = reader.here {
                if reader.take("}") {
                    flush()
                    return result.length > start
                }
                if ch == "\\" {
                    let sub = reader.command()
                    if sub.count == 1 && "&%$#_{}".contains(sub) {
                        buffer += sub
                        continue
                    }
                    flush()
                    if !group(sub, style, depth: depth + 1) { return false }
                } else {
                    guard !ch.isNewline, !"{%$&#~^".contains(ch) else { return false }
                    buffer.append(ch)
                    reader.i += 1
                }
            }
            return false
        }
        let name = reader.command()
        guard group(name, base, depth: 0), reader.done else { return nil }
        return result
    }
}
