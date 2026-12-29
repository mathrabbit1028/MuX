import AppKit
import CoreText

// Keep these files private to MuX. A font declared by the project or
// stored in the document always takes precedence over our copy.
enum AppFonts {
  struct Family {
    let stem: String
    let upright: String
    let hasItalic: Bool
    let aliases: [String]
    var suffix: String { stem.hasSuffix("CJKkr") ? ".otf" : ".ttf" }

    func filename(_ bold: Bool, _ italic: Bool) -> String {
      let weight = bold ? "Bold" : (italic && hasItalic ? "" : upright)
      return stem + "-" + weight + (italic && hasItalic ? "Italic" : "") + suffix
    }
    var files: Set<String> {
      Set((0..<4).map { filename($0 >= 2, $0 % 2 == 1) })
    }
    var fontOptions: String {
      let fileNames = "Path=./MuXFonts/,UprightFont=\(filename(false,false)),BoldFont=\(filename(true,false))"
        + ",ItalicFont=\(filename(false,true)),BoldItalicFont=\(filename(true,true))"
      // With file-based families AutoFakeSlant may only define the regular
      // italic shape. Bind the slanted bold shape to the actual bold file.
      return hasItalic ? fileNames : fileNames + ",ItalicFeatures={FakeSlant=0.18},BoldItalicFeatures={FakeSlant=0.18}"
    }
  }

  static let intel = Family(
    stem: "IntelOneMono", upright: "Regular", hasItalic: true,
    aliases: ["IntelOneMono", "Intel One Mono"])
  static let fira = Family(
    stem: "FiraCode", upright: "Regular", hasItalic: false,
    aliases: ["FiraCode", "Fira Code"])
  static let noto = Family(
    stem: "NotoSansKR", upright: "Regular", hasItalic: false,
    aliases: ["NotoSansKR", "Noto Sans KR"])
  static let seoul = Family(
    stem: "SeoulAlrimTTF", upright: "Medium", hasItalic: false,
    aliases: ["SeoulAlrim", "SeoulAlrimTTF", "SeoulAlrim TTF"])
  static let ioskeley = Family(
    stem: "IoskeleyMonoTermNerdFontMono", upright: "Regular", hasItalic: true,
    aliases: [
      "IoskeleyMonoTermNerdFontMono-Regular", "IoskeleyMonoTerm Nerd Font Mono",
      "IoskeleyMonoTermNFM",
    ])
  static let nanum = Family(
    stem: "NanumMyeongjo", upright: "Regular", hasItalic: false,
    aliases: ["Nanum Myeongjo", "NanumMyeongjo", "나눔명조"])
  static let serif = Family(
    stem: "NotoSerifCJKkr", upright: "Regular", hasItalic: false,
    aliases: ["Noto Serif CJK KR", "NotoSerifCJKkr"])
  static let liberation = Family(
    stem: "LiberationSerif", upright: "Regular", hasItalic: true,
    aliases: ["Liberation Serif", "LiberationSerif"])
  static let sans = Family(
    stem: "NotoSansCJKkr", upright: "Regular", hasItalic: false,
    aliases: ["Noto Sans CJK KR", "NotoSansCJKkr"])
  static let mono = Family(
    stem: "NotoSansMonoCJKkr", upright: "Regular", hasItalic: false,
    aliases: ["Noto Sans Mono CJK KR", "NotoSansMonoCJKkr"])
  static let families = [intel, fira, noto, seoul, ioskeley, nanum, serif, liberation, sans, mono]
  static let folder = Bundle.main.resourceURL!.appendingPathComponent("Fonts")
  static let files = Dictionary(
    uniqueKeysWithValues: (families.flatMap(\.files) + ["SeoulAlrimTTF-ExtraBold.ttf"]).map {
      ($0.lowercased(), $0)
    })
  static func url(_ name: String) -> URL? {
    guard let file = files[(name as NSString).lastPathComponent.lowercased()] else { return nil }
    let location = folder.appendingPathComponent(file)
    if fm.fileExists(atPath:location.path) { return location }
    #if MUX_TESTS
    return nil
    #else
    let optional = supportDir.appendingPathComponent("MuX/Fonts").appendingPathComponent(file)
    return fm.fileExists(atPath:optional.path) ? optional : nil
    #endif
  }
  static func register() {
    for file in files.values {
      if let location = url(file) {
        CTFontManagerRegisterFontsForURL(location as CFURL, .process, nil)
      }
    }
  }

  // Bare fontspec family names must work in the separate XeLaTeX process,
  // too. Leave explicit paths and the stored preamble untouched.
  static func setup(_ profile: ClassProfile) -> String {
    let source = Preamble.masked(
      ([profile.source]
        + profile.resources.compactMap { file, data in
          guard file.hasSuffix(".sty") || file.hasSuffix(".cls") else { return nil }
          return String(data: data, encoding: .utf8)
        }).joined(separator: "\n"))
    guard source.contains("font") else { return "" }
    var declarations = ""
    for family in families where family.files.allSatisfy({ url($0) != nil }) {
      for alias in family.aliases where source.contains("{" + alias + "}") {
        let pattern =
          #"\\set(?:CJK)?(?:main|sans|mono)(?:hangul)?font\s*\{"# + alias + #"\}(?!\s*\[)"#
        guard source.range(of: pattern, options: .regularExpression) != nil else { continue }
        declarations += "\\defaultfontfeatures[\(alias)]{\(family.fontOptions)}"
      }
    }
    return declarations.isEmpty ? "" : "\\AddToHook{package/fontspec/after}{\(declarations)}\n"
  }

  static func write(_ profile: ClassProfile, source: String, to root: URL) throws {
    var needed = Set(ProjectFiles.fontFiles(profile.source))
    for (file, data) in profile.resources
    where !ProjectFiles.isFont(file)
      && ProjectFiles.extensions.contains((file as NSString).pathExtension.lowercased())
    {
      if let text = String(data: data, encoding: .utf8) {
        needed.formUnion(ProjectFiles.fontFiles(text))
      }
    }
    if source.contains("MuXFonts/") {
      let ns = source as NSString
      let matches = assetNames.matches(in: source, range: NSRange(location: 0, length: ns.length))
      for match in matches {
        let name = ns.substring(with: match.range(at: 1))
        if files[name.lowercased()] != nil { needed.insert("MuXFonts/" + name) }
      }
    }
    for name in needed where profile.resources[name] == nil {
      guard let location = url(name) else { continue }
      try ProjectFiles.writeFont(name, from: location, to: root)
    }
  }
  private static let assetNames = try! NSRegularExpression(
    pattern: #"(?:MuXFonts/|(?:Upright|Bold|Italic|BoldItalic)Font=)([A-Za-z0-9-]+\.(?:ttf|otf))"#
  )
}
