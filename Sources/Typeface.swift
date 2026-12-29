import AppKit
import CoreText

// One source of truth for the PDF and the live TextKit editors. The numeric
// face identifiers are persisted in .mux files, so keep their order stable.
struct Typeface: Hashable {
    let face: Int
    let bold: Bool
    let italic: Bool
    let korean: Bool
    init(_ style: Style, korean: Bool) {
        face = korean ? (style.koreanFace ?? 13) : (style.autoFace ? 0 : style.face)
        bold = style.bold
        italic = style.italic
        self.korean = korean
    }
    var variant: Int { (bold ? 2 : 0) + (italic ? 1 : 0) }
    var systemKorean: Bool { korean && face >= 8 }
    var bundled: AppFonts.Family? {
        switch (korean, face) {
        case (false, 13): return AppFonts.intel
        case (false, 14): return AppFonts.fira
        case (false, 15), (true, 17): return AppFonts.noto
        case (false, 16), (true, 18): return AppFonts.seoul
        case (false, 18): return AppFonts.ioskeley
        case (false, 19): return AppFonts.liberation
        case (true, 13): return AppFonts.nanum
        case (true, 19): return AppFonts.serif
        case (true, 20): return AppFonts.sans
        case (true, 21): return AppFonts.mono
        default: return nil
        }
    }
    var synthesizeBold: Bool { bold && korean && [4, 9, 15, 16].contains(face) }
    var synthesizeItalic: Bool { italic && (korean || bundled?.hasItalic == false) }
    var name: String {
        if let bundled, !(korean && face == 13) { return bundled.filename(bold, italic) }
        if !korean && face == 17 { return ["ArialMT", "Arial-ItalicMT", "Arial-BoldMT", "Arial-BoldItalicMT"][variant] }
        if systemKorean {
            switch face {
            case 8: return bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular"
            case 9: return "AppleMyungjo"
            case 14: return bold ? "NanumGothicBold" : "NanumGothic"
            case 15: return "NanumBrush"
            case 16: return "NanumPen"
            default: return bold ? "NanumMyeongjoBold" : "NanumMyeongjo"
            }
        }
        if face >= 8 {
            let names = [
                ["AvenirNext-Regular", "AvenirNext-Italic", "AvenirNext-Bold", "AvenirNext-BoldItalic"],
                ["Georgia", "Georgia-Italic", "Georgia-Bold", "Georgia-BoldItalic"],
                ["HelveticaNeue", "HelveticaNeue-Italic", "HelveticaNeue-Bold", "HelveticaNeue-BoldItalic"],
                [
                    "TimesNewRomanPSMT", "TimesNewRomanPS-ItalicMT", "TimesNewRomanPS-BoldMT",
                    "TimesNewRomanPS-BoldItalicMT",
                ],
                ["Menlo-Regular", "Menlo-Italic", "Menlo-Bold", "Menlo-BoldItalic"],
            ]
            return names[face - 8][variant]
        }
        if korean { return "Un\(hangul[face])\(bold && !synthesizeBold ? "Bold" : "").ttf" }
        var suffix = bold ? "bold" : ""
        if italic { suffix += face == 1 ? "oblique" : "italic" }
        return "\(latin[face])-\(suffix.isEmpty ? "regular" : suffix).otf"
    }
    var xeName: String {
        var features = [String]()
        if synthesizeBold { features.append("embolden=2") }
        if synthesizeItalic { features.append("slant=0.18") }
        let file = bundled.map { "[MuXFonts/\($0.filename(bold, italic))]" } ?? (face < 8 ? "[\(name)]" : name)
        return file + (features.isEmpty ? "" : ":" + features.joined(separator: ";"))
    }

    // Core Text reads the very files XeTeX uses. Do not install fonts or
    // change the user's font book. Cache descriptors independently of size.
    private static let texRoot = MacTeX.lookup("-var-value=TEXMFDIST").map {
        URL(fileURLWithPath: $0).appendingPathComponent("fonts")
    }
    private static var descriptors = [Typeface: CTFontDescriptor]()
    private static var pairs = [[Typeface]: CTFontDescriptor]()
    private func descriptor() -> CTFontDescriptor {
        if let known = Self.descriptors[self] { return known }
        var result: CTFontDescriptor?
        if let bundled, let file = AppFonts.url(bundled.filename(bold,italic)) {
            result = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first
        } else if face < 8 {
            let subdir =
                korean
                ? "truetype/public/unfonts-core" : (face < 2 ? "opentype/public/lm" : "opentype/public/tex-gyre")
            var file = Self.texRoot?.appendingPathComponent(subdir).appendingPathComponent(name)
            if file.map({ fm.fileExists(atPath: $0.path) }) != true, let path = MacTeX.lookup(name),
                path.hasPrefix("/")
            {
                file = URL(fileURLWithPath: path)
            }
            if let file {
                result = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first
            }
        }
        let fallback =
            korean
            ? (bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular")
            : (bold ? "TimesNewRomanPS-BoldMT" : "TimesNewRomanPSMT")
        var d = result ?? CTFontDescriptorCreateWithNameAndSize((face < 8 ? fallback : name) as CFString, 0)
        if synthesizeItalic {
            var matrix = CGAffineTransform(a: 1, b: 0, c: 0.18, d: 1, tx: 0, ty: 0)
            let data = Data(bytes: &matrix, count: MemoryLayout<CGAffineTransform>.size)
            d = CTFontDescriptorCreateCopyWithAttributes(d, [kCTFontMatrixAttribute: data] as CFDictionary)
        }
        Self.descriptors[self] = d
        return d
    }
    func previewFont(size: CGFloat) -> NSFont {
        CTFontCreateWithFontDescriptor(descriptor(), size, nil) as NSFont
    }
    static func preview(_ s: Style, size: CGFloat) -> NSFont {
        let western = Typeface(s, korean: false)
        let ko = Typeface(s, korean: true)
        let key = [western, ko]
        var pair = pairs[key]
        if pair == nil {
            pair = CTFontDescriptorCreateCopyWithAttributes(
                western.descriptor(), [kCTFontCascadeListAttribute: [ko.descriptor()]] as CFDictionary)
            pairs[key] = pair
        }
        return CTFontCreateWithFontDescriptor(pair!, size, nil) as NSFont
    }
}

extension Style {
    // The existing TeX metadata slot also accepts a pair. Old single IDs remain readable.
    var familyCode: Int {
        let latin = autoFace ? -1 : face
        guard let ko = koreanFace else { return latin }
        return 1000 + ko * 100 + latin + 1
    }
    static func supportsFamily(_ value: Int) -> Bool {
        if value < 1000 { return value == -1 || fonts.indices.contains(value) }
        return value % 100 <= fonts.count && koreanFonts.contains { $0.id == (value - 1000) / 100 }
    }
    // Keep the font switch local to one rich-text run (especially a caption
    // that changes back to the inherited class font in the middle).
    func scopedText(_ content: String) -> String {
        let family = familyCode
        let variant = (bold ? 2 : 0) + (italic ? 1 : 0)
        return "\\MuXSpan{\(family)}{\(variant)}{\(content)}"
    }
    mutating func restoreFace(_ family: Int, _ variant: Int) {
        guard Style.supportsFamily(family) else { return }
        koreanFace = family >= 1000 ? (family - 1000) / 100 : nil
        let latin = family >= 1000 ? family % 100 - 1 : family
        if latin == -1 { inheritFace = true } else { fixFace(latin) }
        bold = variant & 2 != 0
        italic = variant & 1 != 0
    }
}

extension Settings {
    var hasHangulFont: Bool {
        let profile = classProfile
        return ([profile.source] + profile.resources.compactMap { key, data in
            ProjectFiles.isFont(key) ? nil : String(data: data, encoding: .utf8)
        })
            .contains {
                $0.contains("\\setmainhangulfont")
                    && Preamble.masked($0).range(of: #"\\setmainhangulfont\b"#, options: .regularExpression) != nil
            }
    }
}
