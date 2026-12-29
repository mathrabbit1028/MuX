import Foundation

// Ranges are Character offsets, just like TeXReader. Only top-level declarations
// belong to the GUI. Keep everything between them (including comments) verbatim.
struct PackageLine {
    let span: Range<Int>
    let command: String
    let options: String
    let names: [String]
    var isClass: Bool { command == "documentclass" }
    func code(_ group: [String], _ opts: String) -> String {
        guard !group.isEmpty else { return "" }
        return "\\" + command + (opts.isEmpty ? "" : "[\(opts)]") + "{\(group.joined(separator:","))}"
    }
}

struct Preamble {
    let text: String
    let header: PackageLine
    let packages: [PackageLine]
    var cls: String { header.names[0] }
    var names: [String] { packages.flatMap(\.names) }
    var options: [String: String] {
        var result = [cls + ".cls": header.options]
        for line in packages { for name in line.names { result[name + ".sty"] = line.options } }
        return result
    }
    static func canonical(_ value: String) -> String {
        var s = value.trimmedTeX
        while s.hasPrefix("./") { s.removeFirst(2) }
        return s
    }
    static func valid(_ name: String) -> Bool {
        name.utf8.count <= 210
            && name.range(
                of: #"^[A-Za-z0-9_+@-][a-zA-Z0-9_+.@-]*(/[a-zA-Z0-9_+@-][a-zA-Z0-9_+.@-]*)*$"#,
                options: .regularExpression) != nil
            && !name.contains("..") && !name.hasSuffix(".")
    }
    // Mask comments, leaving the offsets into the original text unchanged.
    static func masked(_ s: String) -> String {
        var a = Array(s)
        var i = 0
        while i < a.count {
            if a[i] == "\\" {
                i += 2
                continue
            }
            if a[i] == "%" {
                while i < a.count && !a[i].isNewline {
                    a[i] = " "
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return String(a)
    }
    init(_ raw: String, importing: Bool = false) throws {
        guard raw.utf8.count <= 1_000_000, !raw.contains("\0") else {
            throw Problem("Preamble이 너무 크거나 올바른 텍스트가 아닙니다.")
        }
        let s = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = s
        let mask = Self.masked(s)
        guard !mask.contains("^^"),
            mask.range(
                of:
                    #"\\(?:begin\s*\{document\}|end\s*\{document\}|enddocument\b|(?:openin|openout|write|read|catcode|special|input|include|directlua|shipout|immediate|scantokens|loop)\b)"#,
                options: .regularExpression) == nil
        else {
            throw Problem("Preamble에는 본문, 외부 파일 입출력, 실행 명령을 넣을 수 없습니다. 본문 시작 전의 설정만 입력하세요.")
        }
        var r = TeXReader(mask)
        var head: PackageLine?
        var list = [PackageLine]()
        var seen = Set<String>()
        while !r.done {
            if r.here == "{" {
                guard r.group() != nil else { throw Problem("Preamble에서 닫히지 않은 중괄호를 확인하세요.") }
                continue
            }
            if r.here == "}" { throw Problem("Preamble에 불필요한 닫는 중괄호가 있습니다.") }
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let pos = r.i
            let cmd = r.command()
            guard ["documentclass", "usepackage", "RequirePackage"].contains(cmd) else { continue }
            let opts = r.group(true)?.trimmedTeX ?? ""
            guard let body = r.group() else { throw Problem("\\\(cmd)의 대괄호와 중괄호를 확인하세요.") }
            var names = body.components(separatedBy: ",").map(Self.canonical)
            if importing && cmd != "documentclass" && names.count > 1 && names.last == "" { names.removeLast() }
            guard !names.isEmpty else { throw Problem("패키지 이름이 비어 있습니다.") }
            guard names.allSatisfy(Self.valid) else { throw Problem("클래스 또는 패키지 파일 이름을 확인하세요. \(body)") }
            let line = PackageLine(span: pos..<r.i, command: cmd, options: opts, names: names)
            if line.isClass {
                guard head == nil, names.count == 1 else { throw Problem("\\documentclass는 한 번만 지정할 수 있습니다.") }
                head = line
            } else {
                if cmd == "usepackage" && head == nil { throw Problem("\\usepackage는 \\documentclass 다음에 넣어 주세요.") }
                for name in names {
                    guard seen.insert(name).inserted || importing else {
                        throw Problem("\(name) 패키지가 두 번 선언되었습니다. 한 줄에 옵션을 모아 주세요.")
                    }
                }
                list.append(line)
            }
        }
        guard let head else { throw Problem("\\documentclass 선언을 찾지 못했습니다.") }
        header = head
        packages = list
    }
    // Only rewrite declarations affected by duplication. Options in a grouped
    // declaration belong to each original member, never to its new neighbours.
    static func forImport(_ raw: String) throws -> String {
        let input = try Preamble(raw, importing: true)
        let chars = Array(input.text)
        var seen = Set<String>()
        var repeated = Set<String>()
        for name in input.names where !seen.insert(name).inserted { repeated.insert(name) }
        var merged = [String: [String]]()
        var dates = [String: String]()
        var lines = [(PackageLine, Int, String)]()
        var reader = TeXReader(Self.masked(input.text))
        for line in input.packages {
            reader.i = line.span.upperBound
            let date = reader.group(true) ?? ""
            lines.append((line, reader.i, date))
            for name in line.names where repeated.contains(name) {
                if !date.isEmpty { dates[name] = max(dates[name] ?? "", date) }
                func key(_ option: String) -> String {
                    let k = LayoutCode.pair(option).0
                    if name == "geometry" {
                        if ["landscape", "portrait"].contains(k) { return "#orientation" }
                        if k.hasSuffix("paper") && LayoutCode.paperKeys.contains(k) { return "#paper" }
                    }
                    return k
                }
                var opts = merged[name] ?? []
                for opt in LayoutCode.options(line.options) {
                    if let old = opts.firstIndex(where: { key($0) == key(opt) }) {
                        if opts[old] == opt { continue }
                        opts.remove(at: old)
                    }
                    opts.append(opt)
                }
                merged[name] = opts
            }
        }
        seen.removeAll()
        var output = ""
        var cursor = 0
        for (line, end, date) in lines {
            let original = String(chars[line.span])
            guard
                !repeated.isDisjoint(with: line.names)
                    || original.range(of: #",\s*\}$"#, options: .regularExpression) != nil
            else { continue }
            output += String(chars[cursor..<line.span.lowerBound])
            var pieces = [String]()
            for name in line.names where seen.insert(name).inserted {
                let options = merged[name]?.joined(separator: ",") ?? line.options
                let minimum = dates[name] ?? date
                pieces.append(line.code([name], options) + (minimum.isEmpty ? "" : "[\(minimum)]"))
            }
            output += pieces.joined(separator: "\n")
            cursor = end
        }
        if cursor == 0 { return input.text }
        return output + String(chars[cursor...])
    }
    func replacing(_ span: Range<Int>, _ replacement: String) throws -> Preamble {
        var a = Array(text)
        a.replaceSubrange(span, with: replacement)
        let parsed = try Preamble(String(a))
        guard parsed.cls == cls else { throw Problem("클래스는 파일 메뉴에서 변경하세요.") }
        return parsed
    }
    func setting(_ file: String, options: String?) throws -> Preamble {
        if let value = options {
            guard !value.contains("%"), !value.contains("\n"), !value.contains("\r") else {
                throw Problem("한 줄짜리 옵션을 입력하세요.")
            }
            var probe = TeXReader("[" + value + "]")
            guard probe.group(true) == value, probe.done else { throw Problem("옵션 괄호를 확인하세요.") }
        }
        if file == cls + ".cls", let options {
            return try replacing(header.span, header.code([cls], options.trimmedTeX))
        }
        guard file.hasSuffix(".sty") else { throw Problem("스타일 파일 이름을 확인하세요.") }
        let name = String(file.dropLast(4))
        guard Self.valid(name) else { throw Problem("사용할 수 없는 패키지 이름입니다.") }
        if let line = packages.first(where: { $0.names.contains(name) }),
            let index = line.names.firstIndex(of: name)
        {
            var parts = [String]()
            if options == nil {
                parts = [line.code(line.names.filter { $0 != name }, line.options)]
            } else {
                parts.append(line.code(Array(line.names.prefix(index)), line.options))
                parts.append(line.code([name], options!.trimmedTeX))
                parts.append(line.code(Array(line.names.dropFirst(index + 1)), line.options))
            }
            return try replacing(line.span, parts.filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        guard let options else { return self }
        let decl = "\\usepackage" + (options.isEmpty ? "" : "[\(options)]") + "{\(name)}"
        let p = max(header.span.upperBound, packages.last?.span.upperBound ?? 0)
        let chars = Array(text)
        var after = p
        while after < chars.count && (chars[after] == " " || chars[after] == "\t") { after += 1 }
        if after < chars.count && chars[after] == "%" {
            while after < chars.count && !chars[after].isNewline { after += 1 }
        }
        return try replacing(after..<after, "\n" + decl + "\n")
    }
}
struct ClassProfile: Codable, Equatable {
    var source: String
    var resources = [String: Data]()
    var title: String?
    var dependencies: [String] { resources.keys.sorted() }
    func parsed() throws -> Preamble {
        try ProjectFiles.validate(resources)
        return try Preamble(source)
    }
    static func base(_ name: String) -> ClassProfile {
        let options = Settings().options[name + ".cls"] ?? ""
        let opts = options.isEmpty ? "" : "[" + options + "]"
        return ClassProfile(source: "\\documentclass\(opts){\(name)}\n")
    }
    func declarations() -> Declarations {
        var d = Declarations()
        if (try? Preamble(source).cls) == "exam" { d.enableExam() }
        for file in dependencies where !ProjectFiles.isFont(file) {
            if let value = resources[file], let str = String(data: value, encoding: .utf8) { d.read(str) }
        }
        d.read(source)
        return d
    }
}
extension Settings {
    var classProfile: ClassProfile {
        if let profile { return profile }
        func line(_ name: String, _ isClass: Bool) -> String {
            let opts = options[name + (isClass ? ".cls" : ".sty")] ?? ""
            return (isClass ? "\\documentclass" : "\\usepackage") + (opts.isEmpty ? "" : "[\(opts)]")
                + "{\(name)}\n"
        }
        let text = line(cls, true) + packages.map { line($0, false) }.joined() + (imported?.macros ?? "")
        return ClassProfile(source: text)
    }
    mutating func install(_ next: ClassProfile) throws {
        let parsed = try next.parsed()
        profile = next
        cls = parsed.cls
        packages = parsed.names
        options = parsed.options
    }
}
