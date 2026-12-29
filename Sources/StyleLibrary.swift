import Foundation

// A display name is independent of the file name used by \ProvidesClass or
// \ProvidesPackage. A class entry contains only the setup, never body runs.
struct LibraryEntry: Codable, Equatable {
    var id = UUID()
    var name: String
    var file: String
    var resources: [String: Data]
    var preamble: String?
    var isClass: Bool { preamble != nil }
    var description: String?
    init(_ title: String, profile: ClassProfile) throws {
        let p = try profile.parsed()
        name = title.trimmedTeX
        file = p.cls + ".cls"
        resources = profile.resources
        preamble = p.text
    }
    init(_ title: String, style: String, files: [String: Data]) throws {
        name = title.trimmedTeX
        file = style
        resources = ProjectFiles.subset(style, from: files)
        try validate()
    }
    func validate() throws {
        guard !name.isEmpty && name.count <= 72 && name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Problem("라이브러리에 표시할 이름을 1~72자로 입력하세요.")
        }
        try ProjectFiles.validate(resources)
        if let source = preamble {
            guard try Preamble(source).cls + ".cls" == file else { throw Problem("클래스 이름이 일치하지 않습니다.") }
        } else if !file.hasSuffix(".sty") || resources[file] == nil {
            throw Problem("스타일 파일을 찾을 수 없습니다.")
        }
    }
    func profile() throws -> ClassProfile {
        try validate()
        guard let preamble else { throw Problem("문서 클래스가 아닙니다.") }
        return ClassProfile(source: preamble, resources: resources, title: name)
    }
}
extension Library {
    static var database: URL { libraryDir.appendingPathComponent("profiles.json") }
    static func entriesOnDisk() throws -> [LibraryEntry] {
        guard fm.fileExists(atPath: database.path) else { return [] }
        let list = try JSONDecoder().decode([LibraryEntry].self, from: Data(contentsOf: database))
        for entry in list { try entry.validate() }
        return list
    }
    mutating func saveEntries(_ additions: [LibraryEntry], removing: UUID? = nil) throws {
        guard !additions.isEmpty || removing != nil else { return }
        var list = try Self.entriesOnDisk().filter { $0.id != removing }
        for entry in additions {
            try entry.validate()
            guard
                !list.contains(where: {
                    $0.isClass == entry.isClass && $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
                })
            else {
                throw Problem("‘\(entry.name)’ 이름이 이미 있습니다. 다른 이름을 입력하세요.")
            }
            list.append(entry)
        }
        try fm.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: Self.database, options: .atomic)
        entries = list
    }
    func prepared(_ input: ClassProfile, supplement: [String: Data] = [:]) throws -> ClassProfile {
        var resolver = ProjectFiles(root: nil, library: self)
        try resolver.merge(supplement)
        let next = try resolver.resolve(input)
        guard resolver.missing.isEmpty else {
            throw Problem(
                "다음 파일을 찾지 못했습니다.\n" + resolver.missing.joined(separator: ", ")
                    + "\n\n라이브러리에 파일을 등록하거나 MacTeX 설치를 확인하세요.")
        }
        return next
    }
}
