import Foundation

// A single document has one serial compile queue. Keep only successful
// auxiliary files in memory; the scratch directory is private to each job.
final class CompileCache {
    var settings: Settings?
    var aux: Data?
    var bbl: Data?
    var passes = 0
    var bibRuns = 0
    var last: Layout?
}
final class CompileTicket {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    func cancel() {
        lock.lock()
        stopped = true
        let p = process
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }
    func start(_ job: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        if stopped { throw Problem("조판 중단") }
        try job.run()
        process = job
    }
}
extension TeX {
    func compile(in dir: URL, cache: CompileCache, ticket: CompileTicket) throws -> String {
        let aux = dir.appendingPathComponent("mux.aux")
        let bbl = dir.appendingPathComponent("mux.bbl")
        let reusable =
            cache.settings == settings && !library.custom.contains(where: { settings.files.contains($0.file) })
        let oldAux = reusable ? cache.aux : nil
        let oldBbl = reusable && usesBib ? cache.bbl : nil
        let database = curveDatabase
        if needsRefs || usesBib { try oldAux?.write(to: aux) }
        try oldBbl?.write(to: bbl)
        cache.passes = 0
        cache.bibRuns = 0
        func run(_ bib: Bool = false, first: Bool = false) throws -> String {
            let name = bib ? (database == nil ? "bibtex" : "biber") : "xelatex"
            let job = Process()
            guard fm.isExecutableFile(atPath: texbin + "/" + name) else {
                throw Problem("\(name)을 찾지 못했습니다. MacTeX 설치를 확인하세요.")
            }
            job.executableURL = URL(fileURLWithPath: texbin + "/" + name)
            let draft = first && ((usesBib && oldBbl == nil) || (needsRefs && oldAux == nil))
            if bib, let database {
                // Only process the single embedded file in this scratch directory.
                let xml = try Data(contentsOf: dir.appendingPathComponent("mux.bcf"))
                guard xml.count < 8_000_000, !String(decoding: xml, as: UTF8.self).contains("<!DOCTYPE"),
                    let control = try? XMLDocument(data: xml, options: [.nodeLoadExternalEntitiesNever]),
                    let nodes = try? control.nodes(forXPath: "//*[local-name()='datasource']"),
                    nodes.count == 1, let file = nodes.first as? XMLElement,
                    file.attribute(forName:"type")?.stringValue == "file",
                    file.attribute(forName:"glob")?.stringValue == "false",
                    file.stringValue == database else {
                    throw Problem("내장한 이력서 참고문헌 파일을 확인하세요.")
                }
            }
            job.arguments =
                bib
                ? (database == nil ? ["-terse", "mux"] : ["--noconf", "--quiet", "mux"])
                : ["-no-shell-escape", "-halt-on-error", "-file-line-error", "-interaction=nonstopmode"]
                    + (draft ? ["-no-pdf"] : []) + ["mux.tex"]
            job.currentDirectoryURL = dir
            job.environment = [
                "PATH": texbin + ":/usr/bin:/bin", "HOME": NSHomeDirectory(), "TMPDIR": dir.path, "openin_any": "p",
                "openout_any": "p", "max_print_line": "300",
            ]
            let log = dir.appendingPathComponent("output.txt")
            fm.createFile(atPath: log.path, contents: nil)
            let handle = try FileHandle(forWritingTo: log)
            defer { try? handle.close() }
            job.standardInput = FileHandle.nullDevice
            job.standardOutput = handle
            job.standardError = handle
            try ticket.start(job)
            if bib { cache.bibRuns += 1 } else { cache.passes += 1 }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak job] in
                if let job, job.isRunning { job.terminate() }
            }
            job.waitUntilExit()
            let report = String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self)
            guard job.terminationStatus == 0 else {
                let details = report.split(separator: "\n").suffix(13).joined(separator: "\n")
                throw Problem("\(name) 조판을 완료하지 못했습니다.\n" + details)
            }
            return report
        }
        func citations(_ data: Data?) -> [Substring] {
            String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\n").filter {
                $0.hasPrefix("\\citation")
            }
        }
        var report = try run(first: true)
        var rerun = needsRefs && oldAux == nil
        if usesBib && (oldBbl == nil || citations(oldAux) != citations(try? Data(contentsOf: aux))) {
            _ = try run(true)
            rerun = true
        }
        if rerun || ((needsRefs || usesBib) && report.contains("Rerun to get")) {
            report = try run()
            if report.contains("Rerun to get") || database != nil && report.contains("rerun LaTeX") { report = try run() }
        }
        cache.settings = settings
        cache.aux = try? Data(contentsOf: aux)
        cache.bbl = usesBib ? try? Data(contentsOf: bbl) : nil
        return report
    }
}
