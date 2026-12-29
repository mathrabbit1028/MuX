import AppKit

final class TeXImport {
    let root: URL
    let library: Library
    let allowFiles: Bool
    var archive: TeXArchive
    var settings = Settings()
    var metadata = [String: String]()
    var declarations = Declarations()
    var paths = [""]
    var inputs = Set<URL>()
    var warnings = Set<String>()
    var remaining = 60_000_000
    var remainingText = 1_000_000
    var bibFiles = [String]()
    var bibStyle = "unsrt"
    var runs = [Run]()
    var pending = ""
    var atFrameStart = false
    var frameDepth = 0
    var recoveringLegacyFrames = false
    // Existing attachments between typed delimiters, in document order.
    var embeddedObjects = ArraySlice<Block>()
    init(fragmentWith custom: Declarations, project: URL? = nil) {
        library = Library()
        allowFiles = project != nil
        root = project?.standardizedFileURL.resolvingSymlinksInPath() ?? URL(fileURLWithPath: "/", isDirectory: true)
        archive = TeXArchive(name: "", source: "")
        declarations = custom
    }
    init(_ url: URL, library: Library, allowFiles: Bool = true) throws {
        self.library = library
        self.allowFiles = allowFiles
        let main = url.standardizedFileURL.resolvingSymlinksInPath()
        root = main.deletingLastPathComponent()
        let source = try Self.readText(main)
        archive = TeXArchive(name: url.lastPathComponent, source: source)
        inputs.insert(main)
    }
    static func readText(_ url: URL) throws -> String {
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard meta.isRegularFile == true, (meta.fileSize ?? Int.max) <= 8_000_000 else {
            throw Problem("8 MB 이하의 일반 텍스트 파일만 읽을 수 있습니다.")
        }
        let data = try Data(contentsOf: url)
        guard let s = String(data: data, encoding: .utf8), !s.contains("\0") else {
            throw Problem("\(url.lastPathComponent) 파일을 UTF-8 인코딩으로 저장한 뒤 다시 열어 주세요.")
        }
        return s
    }
    func note(_ s: String) {
        if archive.notes.count >= 80 || !warnings.insert(s).inserted { return }
        archive.notes.append(String(s.prefix(200)))
    }
    func asset(_ path: String, extensions: [String]) -> URL? {
        let name = path.trimmedTeX
        guard allowFiles, !name.isEmpty, name.utf8.count < 1024, !name.hasPrefix("/"), !name.contains("\\"),
            !name.contains(":"),
            !name.split(separator: "/").contains(".."), !name.contains("\0")
        else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        for file in extensions.contains(ext) ? [name] : extensions.map({ name + "." + $0 }) {
            let u = root.appendingPathComponent(file).standardizedFileURL.resolvingSymlinksInPath()
            guard u.path.hasPrefix(root.path + "/"), extensions.contains(u.pathExtension.lowercased()),
                let meta = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                meta.isRegularFile == true, let n = meta.fileSize, n <= remaining
            else { continue }
            remaining -= n
            return u
        }
        return nil
    }
    func expand(_ text: String, depth: Int = 0) throws -> String {
        remainingText -= text.utf8.count
        guard remainingText >= 0 else { throw Problem("포함한 파일을 합쳐 본문이 1 MB를 넘습니다. 장 단위로 가져와 주세요.") }
        var r = TeXReader(TeXReader.clean(text))
        var out = ""
        var start = 0
        while !r.done {
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let pos = r.i
            let cmd = r.command()
            if cmd == "end" {
                let mark = r.i
                if r.group()?.trimmedTeX == "document" { return out + r.slice(start) }
                r.i = mark
            }
            if cmd == "begin" {
                let mark = r.i
                if let env = r.group(), ["verbatim", "verbatim*", "lstlisting", "minted"].contains(env),
                    r.environment(env) != nil
                {
                    continue
                }
                r.i = mark
            }
            guard cmd == "input" || cmd == "include"
                || cmd == "makerubric" && archive.source.contains("{curve}") else { continue }
            let name: String
            if let group = r.group() {
                name = group.trimmedTeX
            } else {
                r.spaces()
                let mark = r.i
                while let c = r.here, !c.isWhitespace && !"\\{}".contains(c) { r.i += 1 }
                name = r.slice(mark)
            }
            out += String(r.chars[start..<pos])
            start = r.i
            guard depth < 10, archive.included.count < 64, let u = asset(name, extensions: ["tex"]),
                !inputs.contains(u), let source = try? Self.readText(u)
            else {
                note("포함 파일을 읽을 수 없거나 순환 참조가 있습니다 · " + name)
                out += "〔포함 파일 · \(name)〕"
                continue
            }
            inputs.insert(u)
            archive.included[String(u.path.dropFirst(root.path.count + 1))] = source
            let nested = try expand(source, depth: depth + 1)
            inputs.remove(u)
            out += cmd == "include" ? "\n\n" + nested + "\n\n" : nested
        }
        return out + r.slice(start)
    }
    func read() throws -> MuXDocument {
        if archive.source.contains("% MuX | typesetting source") && archive.source.contains("\\long\\def\\FC#1#2")
        {
            return try readGeneratedOutput()
        }
        let input = TeXReader.unwrapChatDocument(archive.source)
        if input != archive.source { note("복사할 때 추가된 줄 끝 역슬래시와 수식 이스케이프를 정리했습니다.") }
        let expanded = try expand(input)
        if expanded.contains("\\verb") {
            note("코드 환경의 공백과 주석이 달라질 수 있습니다.")
        }
        var body = expanded
        if let begin = expanded.range(of: #"\\begin\s*\{document\}"#, options: .regularExpression) {
            var raw = String(expanded[..<begin.lowerBound])
            let original = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
                of: "\r", with: "\n")
            let mask = Preamble.masked(original)
            if let position = mask.range(of: #"\\begin\s*\{document\}"#, options: .regularExpression) {
                let prefix = String(original.prefix(mask.distance(from: mask.startIndex, to: position.lowerBound)))
                if TeXReader.clean(prefix).trimmedTeX == raw.trimmedTeX {
                    raw = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
                }
            }
            try preamble(raw)
            body = String(expanded[begin.upperBound...])
            guard let end = body.range(of: #"\\end\s*\{document\}"#, options: .regularExpression) else {
                throw Problem("문서 끝에 \\end{document}가 없습니다. 파일을 확인해 주세요.")
            }
            body = String(body[..<end.lowerBound])
        } else if expanded.contains("\\documentclass") {
            throw Problem("\\begin{document}를 찾을 수 없습니다. 프로젝트의 메인 .tex 파일을 선택하세요.")
        }
        if settings.profile == nil { try settings.install(settings.classProfile) }
        declarations = settings.classProfile.declarations()
        parse(body, .body)
        return try finish()
    }
    func finish() throws -> MuXDocument {
        var bibs = [String]()
        var names = [String]()
        var bibURLs = Set<URL>()
        for key in bibFiles {
            guard let u = asset(key, extensions: ["bib"]), let data = try? Self.readText(u) else {
                note("참고문헌 파일을 가져오지 못했습니다 · \(key)")
                continue
            }
            guard bibURLs.insert(u).inserted else { continue }
            bibs.append(data)
            names.append(u.lastPathComponent)
        }
        if bibs.isEmpty, let url = asset("references.bib", extensions: ["bib"]),
            let source = try? Self.readText(url)
        {
            bibs.append(source)
            names.append(url.lastPathComponent)
        }
        if !bibs.isEmpty {
            settings.bibliography = Bibliography(
                source: bibs.joined(separator: "\n\n"), name: names.joined(separator: ", "), style: bibStyle)
        }
        if settings.bibliography == nil && !runs.contains(where: { $0.text.contains("\\begin{thebibliography}") })
            && runs.contains(where: { $0.text.contains("\\cite{") }) {
            note("인용 탭의 ‘인용 자료 수정’에서 참고문헌을 추가하세요.")
        }
        guard runs.allSatisfy({ $0.style.valid && ($0.block?.valid ?? true) }) else {
            throw Problem("변환한 문서에 잘못된 서식이나 개체가 있습니다.")
        }
        archive.keepsTextFrames = true
        settings.imported = archive
        return MuXDocument(settings: settings, runs: runs)
    }
    func preamble(_ text: String) throws {
        let cleaned = TeXReader.clean(text)
        var r = TeXReader(cleaned)
        var hasClass = false
        while !r.done {
            if r.here == "{" && r.group() != nil { continue }
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let name = r.command()
            switch name {
            case "documentclass": hasClass = true
            case "title", "author", "date":
                _ = r.group(true)
                metadata[name] = r.group()
            case "graphicspath":
                var dirs = TeXReader(r.group() ?? "")
                while let path = dirs.group() { paths.append(path + (path.hasSuffix("/") ? "" : "/")) }
            case "bibliographystyle", "bibliography", "addbibresource": bibliography(name, &r)
            default: break
            }
        }
        let input = ClassProfile(
            source: try Preamble.forImport(hasClass ? text : "\\documentclass{article}\n" + text))
        var resolver = ProjectFiles(root: allowFiles ? root : nil, library: library)
        let next = try resolver.resolve(input)
        try settings.install(next)
        if allowFiles, next.source.contains("\\photo"), settings.cls == "curve" {
            var scan = TeXReader(Preamble.masked(next.source))
            while !scan.done {
                guard scan.here == "\\" else { scan.i += 1; continue }
                guard scan.command() == "photo" else { continue }
                _ = scan.group(true)
                guard let path = scan.group(),
                    let u = asset(path, extensions: ["jpg","jpeg","png"]),
                    let bytes = try? Data(contentsOf:u), bytes.count < 8_000_000 else { continue }
                let key = String(u.path.dropFirst(root.path.count + 1))
                if Preamble.valid(key) { archive.headerImages = [key:bytes] }
            }
        }
        for file in resolver.missing { note("파일을 찾을 수 없습니다 · \(file)") }
    }
    func bibliography(_ name: String, _ r: inout TeXReader) {
        _ = r.group(true)
        guard let value = r.group() else { return }
        if name == "bibliographystyle" {
            if Bibliography.styles.contains(value) {
                bibStyle = value
            } else {
                note("지원하지 않는 참고문헌 스타일 \(value)을 unsrt로 변경했습니다.")
            }
        } else {
            bibFiles += value.components(separatedBy: ",").map(\.trimmedTeX)
        }
    }
}
