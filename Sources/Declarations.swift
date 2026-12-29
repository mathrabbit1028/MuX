import Foundation

// Only inspect the resources explicitly enabled for this document.
struct Declarations {
    private(set) var slides = false
    private(set) var exam = false
    mutating func enableExam() {
        exam = true
        environments.formUnion(["questions", "parts", "subparts", "subsubparts"])
        for item in [
            "gradetable", "bonusgradetable", "combinedgradetable", "pointtable", "numpoints", "numpages",
            "numquestions", "numparts",
        ] {
            commands[item] = 0
        }
    }
    var commands = [String: Int]()
    var layoutAliases = [String: String]()
    var environments = Set<String>()
    var environmentArgs = [String: Int]()
    var environmentSignature = [String: [Character]]()
    var optionalEnvironmentArgs = Set<String>()
    var transformedEnvironments = Set<String>()
    mutating func read(_ source: String) {
        let text =
            source.split(separator: "\n", omittingEmptySubsequences: false).map {
                $0.prefix(while: { $0 != "%" })
            }.joined(separator: "\n") as NSString
        func find(_ pattern: String, _ add: (String, String, String) -> Void) {
            let regex = try! NSRegularExpression(pattern: pattern)
            for m in regex.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                func value(_ i: Int) -> String {
                    guard m.numberOfRanges > i, m.range(at: i).location != NSNotFound else { return "" }
                    return text.substring(with: m.range(at: i))
                }
                add(value(1), value(2), value(3))
            }
        }
        find(#"\\(?:LoadClass|LoadClassWithOptions)\s*(?:\[[^\]]*\]\s*)?\{exam\}"#) { _, _, _ in enableExam() }
        func vertical(_ name: String, _ count: Int) {
            commands[name] = count
            layoutAliases[name] = "par"
        }
        find(#"\\(?:LoadClass|LoadClassWithOptions|documentclass)\s*(?:\[[^\]]*\]\s*)?\{([^}]+)\}"#) { cls, _, _ in
            switch cls {
            case "acmart":
                vertical("ccsdesc", 1)
                vertical("keywords", 1)
                vertical("balance", 0)
                vertical("nobalance", 0)
                vertical("FloatBarrier", 0)
                vertical("appendix", 0)
            case "curve":
                vertical("makeheaders", 0)
                vertical("makerubrichead", 1)
                vertical("prefix", 1)
                vertical("nocite", 1)
                vertical("printbibliography", 0)
            case "beamer", "if-beamer":
                slides = true
                for command in ["titlepage", "section", "subsection"] {
                    vertical(command, command == "titlepage" ? 0 : 1)
                }
                for env in ["block", "exampleblock", "alertblock"] { environmentArgs[env] = 1 }
                environments.formUnion(["frame","alertblock","block","exampleblock","example"])
            default: break
            }
        }
        find(
            #"\\(?:newcommand|renewcommand|providecommand|DeclareRobustCommand)\*?\s*\{?\\([A-Za-z]+)\}?\s*(?:\[(\d)\]\s*(\[[^\]]*\])?)?"#
        ) { name, n, defaultValue in
            commands[name] = max(0, (Int(n) ?? 0) - (defaultValue.isEmpty ? 0 : 1))
        }
        find(#"\\(?:New|Renew|Provide)DocumentCommand\s*\{?\\([A-Za-z]+)\}?\s*\{([mo\s]+)\}"#) { name, args, _ in
            commands[name] = args.filter { $0 == "m" }.count
        }
        // A direct wrapper around a page or spacing command must also run outside a box.
        find(
            #"\\(?:newcommand|renewcommand|providecommand|DeclareRobustCommand)\*?\s*\{?\\([a-zA-Z]+)\}?\s*(?:\[\d\]\s*(?:\[[^\]]*\]\s*)?)?\{\s*\\([a-zA-Z]+)"#
        ) { name, head, _ in
            if head == "begin" && slides {
                layoutAliases[name] = "par"
            } else if Syntax.vertical.contains(head) || Syntax.horizontal.contains(head) {
                layoutAliases[name] = head
            } else {
                layoutAliases[name] = nil
            }
        }
        find(
            #"\\(?:newenvironment|renewenvironment|newtheorem)\*?\s*\{(\#(EnvironmentTree.identifier))\}\s*(?:\[(\d)\]\s*(\[[^\]]*\])?)?"#
        ) {
            name, n, defaultValue in
            environments.insert(name)
            environmentArgs[name] = max(0, (Int(n) ?? 0) - (defaultValue.isEmpty ? 0 : 1))
            if !defaultValue.isEmpty { optionalEnvironmentArgs.insert(name) }
        }
        find(#"\\(?:newtcolorbox|renewtcolorbox)\s*(?:\[[^\]]*\]\s*)?\{(\#(EnvironmentTree.identifier))\}\s*(?:\[(\d)\]\s*(\[[^\]]*\])?)?"#) {
            name, n, defaultValue in
            environments.insert(name)
            transformedEnvironments.insert(name)
            environmentArgs[name] = max(0, (Int(n) ?? 0) - (defaultValue.isEmpty ? 0 : 1))
            if !defaultValue.isEmpty { optionalEnvironmentArgs.insert(name) }
        }
        find(#"\\newtheorem\*?\s*\{(\#(EnvironmentTree.identifier))\}"#) {
            name, _, _ in optionalEnvironmentArgs.insert(name)
        }
        // xparse can interleave mandatory arguments with several optional
        // arguments and balanced defaults. Their order matters.
        var reader = TeXReader(text as String)
        while !reader.done {
            guard reader.here == "\\" else { reader.i += 1; continue }
            let cmd = reader.command()
            guard ["New","Renew","Provide","Declare"].contains(where: { cmd == $0+"DocumentEnvironment" }),
                  let name = reader.group()?.trimmedTeX, let spec = reader.group() else { continue }
            environments.insert(name)
            var r = TeXReader(spec)
            var signature = [Character]()
            var valid = true
            while let c = r.here {
                r.i += 1
                if c.isWhitespace || c == "+" || c == "!" { continue }
                if c == "O", r.group() != nil { signature.append("o") }
                else if "oms".contains(c) { signature.append(c) }
                else if c == "b" { continue }
                else { valid = false; break }
            }
            guard valid else { continue }
            environmentSignature[name] = signature
            environmentArgs[name] = signature.filter { $0 == "m" }.count
            if signature.contains("o") { optionalEnvironmentArgs.insert(name) }
        }
    }
}
extension Editor {
    func declarations() -> Declarations {
        if let profile = settings.profile { return profile.declarations() }
        var d = Declarations()
        if settings.cls == "exam" { d.enableExam() }
        if let macros = settings.imported?.macros { d.read(macros) }
        for entry in library.custom where settings.files.contains(entry.file) {
            if let str = try? String(contentsOf: libraryDir.appendingPathComponent(entry.file), encoding: .utf8) {
                d.read(str)
            }
        }
        return d
    }
}
