// Native macOS icon source. Everything scales in a 1024 pt coordinate system.
import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
func render(_ size: Int, name: String) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:size, pixelsHigh:size,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
        colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
    let context = NSGraphicsContext.current!.cgContext
    let scale = CGFloat(size) / 1024
    context.scaleBy(x:scale, y:scale)
    let inset: CGFloat = size <= 32 ? 68 : 100
    let rect = CGRect(x:inset, y:inset, width:1024-2*inset, height:1024-2*inset)
    let radius = rect.width * 0.225
    let tile = NSBezierPath(roundedRect:rect, xRadius:radius, yRadius:radius)
    context.saveGState()
    context.setShadow(offset:CGSize(width:0,height:-16),blur:25,color:NSColor.black.withAlphaComponent(0.22).cgColor)
    color(0x9279C7).setFill()
    tile.fill()
    context.restoreGState()
    let surface = NSBezierPath(roundedRect:rect.insetBy(dx:2,dy:4).offsetBy(dx:0,dy:3),
                               xRadius:radius-2, yRadius:radius-2)
    NSGradient(starting:color(0xB6A0E8),ending:color(0xEAE2FF))!.draw(in:surface,angle:90)
    NSColor.white.withAlphaComponent(0.57).setStroke()
    surface.lineWidth = 3
    surface.stroke()
    if size <= 32 {
        context.translateBy(x:-51.2,y:-51.2)
        context.scaleBy(x:1.10,y:1.10)
    }
    // A paper fold and the two tines of a nib share one diagonal.
    func sheet(_ x: CGFloat, _ y: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to:NSPoint(x:x,y:y))
        return p
    }
    func gradient(_ shape: NSBezierPath, _ top: Int, _ bottom: Int, _ angle: CGFloat) {
        NSGradient(starting:color(bottom),ending:color(top))!.draw(in:shape,angle:angle)
    }
    context.saveGState()
    context.setShadow(offset:CGSize(width:0,height:-10),blur:20,
                      color:color(0x432087).withAlphaComponent(0.22).cgColor)
    let page = sheet(231,240)
    page.curve(to:.init(x:405,y:733), controlPoint1:.init(x:297,y:449), controlPoint2:.init(x:222,y:688))
    page.curve(to:.init(x:787,y:788), controlPoint1:.init(x:512,y:759), controlPoint2:.init(x:667,y:717))
    page.curve(to:.init(x:709,y:440), controlPoint1:.init(x:800,y:689), controlPoint2:.init(x:785,y:514))
    page.curve(to:.init(x:247,y:224), controlPoint1:.init(x:601,y:336), controlPoint2:.init(x:376,y:355))
    page.close()
    color(0xFAF9FF).setFill()
    page.fill()
    context.restoreGState()
    gradient(page,0xFFFFFF,0xEDE4FF,60)

    let fold = sheet(231,240)
    fold.curve(to:.init(x:787,y:788),controlPoint1:.init(x:396,y:670),controlPoint2:.init(x:623,y:583))
    fold.curve(to:.init(x:670,y:389),controlPoint1:.init(x:755,y:635),controlPoint2:.init(x:804,y:495))
    fold.curve(to:.init(x:247,y:224),controlPoint1:.init(x:562,y:302),controlPoint2:.init(x:386,y:355))
    fold.close()
    gradient(fold,0x9870DC,0x59389E,40)
    let nib = sheet(218,240)
    nib.curve(to:.init(x:369,y:567),controlPoint1:.init(x:302,y:365),controlPoint2:.init(x:323,y:517))
    nib.line(to:.init(x:542,y:612))
    nib.line(to:.init(x:620,y:534))
    nib.line(to:.init(x:575,y:361))
    nib.curve(to:.init(x:240,y:218),controlPoint1:.init(x:533,y:329),controlPoint2:.init(x:380,y:307))
    nib.close()
    gradient(nib,0x493171,0x2B1946,85)
    let facet = sheet(229,229)
    facet.line(to:.init(x:581,y:573))
    facet.line(to:.init(x:620,y:534))
    facet.line(to:.init(x:575,y:361))
    facet.curve(to:.init(x:240,y:218),controlPoint1:.init(x:533,y:329),controlPoint2:.init(x:380,y:307))
    facet.close()
    color(0xAC8AFF).withAlphaComponent(0.18).setFill()
    facet.fill()
    let width: CGFloat = size <= 32 ? 34 : 18
    let cut = sheet(229,229)
    cut.line(to:.init(x:423,y:423))
    cut.lineWidth = width
    color(0xF8F4FF).setStroke()
    cut.stroke()
    let hole: CGFloat = size <= 32 ? 54 : 43
    color(0xF8F4FF).setFill()
    NSBezierPath(ovalIn:NSRect(x:423-hole,y:423-hole,width:2*hole,height:2*hole)).fill()
    try bitmap.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent(name))
}
for points in [16,32,128,256,512] {
    for factor in 1...2 {
        let suffix = factor == 2 ? "@2x" : ""
        try render(points*factor, name:"icon_\(points)x\(points)\(suffix).png")
    }
}
