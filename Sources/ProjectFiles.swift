import Foundation

// Consult the local TeX installation only. No downloads or shell commands.
enum MacTeX {
    static func lookup(_ arg: String) -> String? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: texbin + "/kpsewhich")
        p.arguments = [arg]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmedTeX
    }
    static let index: Set<String> = {
        var result = Set<String>()
        for variable in ["TEXMFDIST", "TEXMFLOCAL"] {
            guard let path = lookup("-var-value=" + variable), path.hasPrefix("/"),
                let list = try? String(contentsOfFile: path + "/ls-R", encoding: .utf8)
            else { continue }
            var active = false
            for line in list.split(separator: "\n") {
                if line.hasPrefix("./") && line.hasSuffix(":") {
                    active = line.hasPrefix("./tex/")
                    continue
                }
                if active && (line.hasSuffix(".sty") || line.hasSuffix(".cls")) { result.insert(String(line)) }
            }
        }
        return result
    }()
    static let packages = index.filter { $0.hasSuffix(".sty") && Preamble.valid(String($0.dropLast(4))) }.map {
        String($0.dropLast(4))
    }.sorted()
    static func installed(_ file: String) -> Bool {
        if index.contains(file) { return true }
        guard ProjectFiles.valid(file), !file.hasPrefix("-") else { return false }
        return lookup(file)?.isEmpty == false
    }
}

struct ProjectFiles {
    var root: URL?
    let library: Library
    var available = [String: Data]()
    var files = [String: Data]()
    var missing = [String]()
    var visited = Set<String>()
    static let extensions = ["cls", "sty", "clo", "cfg", "def", "tex", "fd", "ldf"]
    static func isFont(_ name: String) -> Bool {
        ["ttf", "otf"].contains((name as NSString).pathExtension.lowercased())
    }
    static func valid(_ name: String) -> Bool {
        let suffix = (name as NSString).pathExtension.lowercased()
        return (extensions.contains(suffix) || isFont(name) || ["jpg","jpeg","png"].contains(suffix))
            && Preamble.valid(name) && !name.hasPrefix("-")
            && name.lowercased() != "mux.tex" && name.lowercased() != "texmf.cnf"
    }
    static func validate(_ files: [String: Data]) throws {
        guard files.count <= 150, files.values.reduce(0, { $0 + $1.count }) <= 16_000_000,
            files.keys.allSatisfy(valid), Set(files.keys.map { $0.lowercased() }).count == files.count
        else {
            throw Problem("내장 파일의 이름, 개수 또는 용량을 확인하세요. 최대 150개, 합계 16 MB까지 지원합니다.")
        }
    }
    // Only literal fontspec paths relative to the project. Never enumerate a
    // directory or interpret a macro, wildcard or path outside the project.
    static func fontFiles(_ source: String) -> [String] {
        guard source.contains("Path") else { return [] }
        var r = TeXReader(Preamble.masked(source))
        var files = [String]()
        while !r.done {
            guard r.here == "\\" else { r.i += 1; continue }
            let cmd = r.command()
            guard ["setmainfont", "setsansfont", "setmonofont", "setmathfont",
                "setmainhangulfont", "setsanshangulfont", "setmonohangulfont",
                "setCJKmainfont", "setCJKsansfont", "setCJKmonofont"].contains(cmd) else { continue }
            let first = r.group(true)
            guard let family = r.group(), let options = first ?? r.group(true) else { continue }
            var values = [String:String]()
            for option in LayoutCode.options(options) {
                let parts = option.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    values[String(parts[0]).trimmedTeX] = String(parts[1]).trimmedTeX
                        .trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
                }
            }
            guard let path = values["Path"], !path.isEmpty, path.hasSuffix("/") else { continue }
            values["UprightFont"] = values["UprightFont"] ?? "*"
            for key in ["UprightFont","BoldFont","ItalicFont","BoldItalicFont","SlantedFont"] {
                guard let mask = values[key], !mask.isEmpty, mask.utf8.count < 210, family.utf8.count < 210 else { continue }
                let file = Preamble.canonical(path + mask.replacingOccurrences(of: "*", with: family)
                    + (values["Extension"] ?? ""))
                if isFont(file), valid(file) { files.append(file) }
            }
        }
        return files
    }
    static func references(_ data: Data) -> [String] {
        guard !data.prefix(4).contains(0) else { return [] }
        let s = Preamble.masked(String(decoding: data, as: UTF8.self))
        var cursor = TeXReader(s)
        var names = fontFiles(s)
        while !cursor.done {
            if cursor.here != "\\" {
                cursor.i += 1
                continue
            }
            let cmd = cursor.command()
            if cmd == "endinput" { break }
            if cmd == "input" || cmd == "InputIfFileExists" {
                let raw: String
                if let group = cursor.group() {
                    raw = group.trimmedTeX
                } else {
                    cursor.spaces()
                    let mark = cursor.i
                    while let c = cursor.here, !c.isWhitespace && !"\\{}".contains(c) { cursor.i += 1 }
                    raw = cursor.slice(mark)
                }
                let path = (raw as NSString).pathExtension.isEmpty ? raw + ".tex" : raw
                if valid(Preamble.canonical(path)) { names.append(Preamble.canonical(path)) }
                continue
            }
            guard
                ["RequirePackage", "RequirePackageWithOptions", "LoadClass", "LoadClassWithOptions", "usepackage"]
                    .contains(cmd)
            else { continue }
            _ = cursor.group(true)
            let ext = cmd.hasPrefix("LoadClass") ? ".cls" : ".sty"
            for name in (cursor.group() ?? "").components(separatedBy: ",") {
                let file = Preamble.canonical(name) + ext
                if valid(file) { names.append(file) }
            }
        }
        return names
    }
    func local(_ file: String) throws -> Data? {
        guard let root else { return nil }
        let parent = root.standardizedFileURL.resolvingSymlinksInPath()
        let target = parent.appendingPathComponent(file).standardizedFileURL.resolvingSymlinksInPath()
        guard target.path.hasPrefix(parent.path + "/"),
            target.pathExtension.lowercased() == (file as NSString).pathExtension.lowercased(),
            fm.fileExists(atPath: target.path)
        else { return nil }
        let attr = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attr.isRegularFile == true, let size = attr.fileSize, size <= 8_000_000 else {
            throw Problem("\(file) 파일을 읽을 수 없습니다. 파일당 8 MB 이하를 지원합니다.")
        }
        return try Data(contentsOf: target)
    }
    mutating func merge(_ extra: [String: Data]) throws {
        try Self.validate(extra)
        for (key, data) in extra {
            if let existing = available[key] ?? files[key], existing != data {
                throw Problem("\(key)의 내용이 현재 문서와 다릅니다. 같은 이름의 기존 스타일을 먼저 제거하세요.")
            }
            available[key] = data
        }
    }
    mutating func collect(_ name: String, parent: String = "", depth: Int = 0, direct: Bool = true) throws {
        guard Self.valid(name), depth < 40, visited.count < 500 else {
            throw Problem("파일 이름이나 의존 관계가 올바르지 않습니다 · \(name)")
        }
        guard visited.insert(name).inserted else { return }
        var data = available[name]
        if data == nil { data = try local(name) }
        if data == nil && !parent.isEmpty && !name.contains("/") {
            data = try local(parent + "/" + name)
        }
        if data == nil, Self.isFont(name) {
            let matches = library.entries.compactMap { $0.resources[name] }
            if let first = matches.first, matches.allSatisfy({ $0 == first }) { data = first }
            if data == nil, AppFonts.url(name) != nil { return }
        }
        if data == nil, library.custom.contains(where: { $0.file == name }) {
            data = try? Data(contentsOf: libraryDir.appendingPathComponent(name))
        }
        if data == nil && !MacTeX.index.contains(name) && (name.hasSuffix(".sty") || name.hasSuffix(".cls")) {
            let matches = library.entries.filter { $0.file == name }
            if matches.count == 1, let match = matches.first, let content = match.resources[name] {
                try merge(match.resources)
                data = content
            }
        }
        guard let data else {
            if (direct || name.hasSuffix(".sty") || name.hasSuffix(".cls")) && !MacTeX.installed(name) {
                missing.append(name)
            }
            return
        }
        files[name] = data
        try Self.validate(files)
        if Self.isFont(name) { return }
        let parent = (name as NSString).deletingLastPathComponent
        for file in Self.references(data) {
            try collect(file, parent: parent, depth: depth + 1, direct: false)
        }
    }
    // Compute a new closure on each edit, so removed packages are not exported.
    mutating func resolve(_ candidate: ClassProfile) throws -> ClassProfile {
        let p = try candidate.parsed()
        try merge(candidate.resources)
        for name in [p.cls + ".cls"] + p.names.map({ $0 + ".sty" }) { try collect(name) }
        for name in Self.fontFiles(p.text) { try collect(name) }
        var next = candidate
        next.resources = files
        return next
    }
    static func subset(_ file: String, from pool: [String: Data]) -> [String: Data] {
        var result = [String: Data]()
        var stack = [file]
        while let key = stack.popLast() {
            guard result[key] == nil, let data = pool[key] else { continue }
            result[key] = data
            if !isFont(key) { stack.append(contentsOf: references(data)) }
        }
        return result
    }
    static func write(_ files: [String: Data], to root: URL) throws {
        try validate(files)
        try writeChecked(files, to: root)
    }
    // Bundled CJK fonts can exceed the document attachment size limit.
    // Accept only the exact app asset, with a validated destination.
    static func writeFont(_ name: String, from file: URL, to root: URL) throws {
        guard valid(name), AppFonts.url(name) == file else { throw Problem("글꼴 경로를 확인하세요.") }
        try writeChecked([name: try Data(contentsOf: file, options: .mappedIfSafe)], to: root)
    }
    private static func writeChecked(_ files: [String: Data], to root: URL) throws {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var todo = [(URL, Data)]()
        for (name, bytes) in files {
            let url = base.appendingPathComponent(name)
            var cursor = base
            for part in name.split(separator: "/") {
                cursor.appendPathComponent(String(part))
                if (try? fm.destinationOfSymbolicLink(atPath: cursor.path)) != nil {
                    throw Problem("심볼릭 링크를 통해 내보낼 수 없습니다 · \(name)")
                }
            }
            if fm.fileExists(atPath: url.path) {
                guard (try? Data(contentsOf: url)) == bytes else {
                    throw Problem("\(name) 파일이 이미 있습니다. 내용이 다르므로 빈 폴더를 선택하세요.")
                }
            } else {
                todo.append((url, bytes))
            }
        }
        for (url, data) in todo {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .withoutOverwriting)
        }
    }
}
