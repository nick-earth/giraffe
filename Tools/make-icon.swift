// Draws the app icon: a giraffe in the app's amber, whose horns fork like a branch.
//   make-icon iconset <folder>          flat light icon at every size, for Giraffe.icns
//   make-icon layers <Giraffe.icon>     layered Icon Composer file with light, dark and tinted colours
//   make-icon giraffe <file.png>        the giraffe as a one-colour symbol, for the disk image's icon (Tools/dmg)
//   make-icon preview <file.png>        the three colourings side by side (flat, without Apple's finish)
import AppKit

typealias P = CGPoint
func p(_ x: CGFloat, _ y: CGFloat) -> P { P(x: x, y: y) }
func color(_ h: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }

// MARK: Shapes, on a 1024 grid with y up. The tile is the 824 square in the middle.
// The giraffe is drawn on the tile itself, 1024 wide with y down, then placed in that square.
let place = CGAffineTransform(a: 824.0 / 1024, b: 0, c: 0, d: -824.0 / 1024, tx: 100, ty: 924)
func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil) }
func stroke(_ w: CGFloat, _ build: (CGMutablePath) -> Void) -> CGPath {
    let m = CGMutablePath(); build(m); return m.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10)
}
func shape(_ build: (CGMutablePath) -> Void) -> CGPath { let m = CGMutablePath(); build(m); m.closeSubpath(); return m }
extension CGMutablePath {
    /// A curve to (x, y) through two control points.
    func c(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ d: CGFloat, _ e: CGFloat) { addCurve(to: p(x, y), control1: p(a, b), control2: p(d, e)) }
}
/// A spot with rounded corners.
func patch(_ q: [(CGFloat, CGFloat)]) -> CGPath {
    let m = CGMutablePath(); m.addLines(between: q.map { p($0.0, $0.1) }); m.closeSubpath()
    return m.union(m.copy(strokingWithWidth: 30, lineCap: .round, lineJoin: .round, miterLimit: 10))
}

/// The app's amber branch colour (Theme.palette), a little brighter so it doesn't look muddy as a whole tile.
let base: UInt32 = 0xD98A08
/// The tile colour moved towards white (above 0) or black (below 0).
func mix(_ a: Double) -> UInt32 { var r: UInt32 = 0
    for s in [16, 8, 0] as [UInt32] { let v = Double(base >> s & 255), t = a >= 0 ? v + (255 - v) * a : v * (1 + a); r |= UInt32(t.rounded()) << s }
    return r }
struct Layer { let name: String, light: UInt32, dark: UInt32, tinted: UInt32, paths: [CGPath] }
struct Tile { let top: UInt32, bottom: UInt32 }
let tiles = (light: Tile(top: mix(0.06), bottom: mix(-0.10)), dark: Tile(top: mix(-0.52), bottom: mix(-0.74)), tinted: Tile(top: 0x3A3A3A, bottom: 0x1A1A1A))

let neck = shape { m in m.move(to: p(196, 1040)); m.c(404, 400, 330, 850, 400, 610); m.c(520, 286, 406, 330, 450, 286)
    m.c(806, 430, 630, 286, 716, 372); m.c(782, 540, 872, 474, 852, 540); m.c(612, 528, 716, 540, 660, 544); m.c(596, 1040, 560, 600, 560, 850) }
let ear = shape { m in m.move(to: p(436, 372)); m.c(268, 300, 380, 372, 300, 356); m.c(462, 318, 340, 268, 420, 276) }
let coat = [patch([(452, 566), (506, 556), (508, 640), (440, 654)]), patch([(418, 736), (498, 716), (510, 786), (446, 840), (386, 816)]),
    patch([(330, 914), (374, 890), (424, 922), (404, 1070), (262, 1070)]), patch([(494, 890), (532, 862), (540, 1070), (480, 1070), (486, 940)])]

/// Back to front.
let layers: [Layer] = [
    Layer(name: "horn-back", light: mix(0.7), dark: mix(0.36), tinted: 0xA0A0A0, paths: [stroke(50) { $0.move(to: p(580, 340)); $0.c(632, 170, 584, 260, 632, 250) }, dot(632, 162, 62)]),
    Layer(name: "horn-front", light: mix(0.92), dark: mix(0.76), tinted: 0xEDEDED, paths: [stroke(54) { $0.move(to: p(490, 350)); $0.c(456, 150, 490, 260, 456, 240) }, dot(456, 142, 68)]),
    Layer(name: "ear", light: mix(0.42), dark: mix(0.06), tinted: 0x787878, paths: [ear]),
    Layer(name: "giraffe", light: mix(0.6), dark: mix(0.20), tinted: 0xB4B4B4, paths: [neck]),
    Layer(name: "spots", light: mix(0.95), dark: mix(0.84), tinted: 0xF5F5F5, paths: coat),
    Layer(name: "eye", light: mix(1), dark: mix(1), tinted: 0xFFFFFF, paths: [dot(606, 396, 25)]),
].map { l in var t = place; return Layer(name: l.name, light: l.light, dark: l.dark, tinted: l.tinted, paths: l.paths.map { $0.copy(using: &t)! }) }

// MARK: Flat pictures
func paint(_ ctx: CGContext, _ tile: Tile, _ pick: (Layer) -> UInt32) {
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)); ctx.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(tile.bottom), color(tile.top)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: p(0, 100), end: p(0, 924), options: [])
    for l in layers { ctx.setFillColor(color(pick(l))); for q in l.paths { ctx.addPath(q); ctx.fillPath() } }
    ctx.restoreGState()
}
func png(_ w: Int, _ h: Int, _ file: String, _ draw: (CGContext) -> Void) {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}

// MARK: The layered file. Its canvas is the tile itself; macOS adds the corners and margin.
func svg(_ l: Layer) -> String {
    let k: CGFloat = 1024 / 824
    func s(_ q: P) -> String { String(format: "%.2f %.2f", (q.x - 100) * k, (924 - q.y) * k) }
    let paths = l.paths.map { path -> String in
        var d = ""
        path.applyWithBlock { e in let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M" + s(q[0])
            case .addLineToPoint: d += "L" + s(q[0])
            case .addQuadCurveToPoint: d += "Q" + s(q[0]) + " " + s(q[1])
            case .addCurveToPoint: d += "C" + s(q[0]) + " " + s(q[1]) + " " + s(q[2])
            case .closeSubpath: d += "Z"
            @unknown default: break } }
        return "<path d=\"\(d)\" fill=\"\(String(format: "#%06X", l.light))\"/>" }
    return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\">\n\(paths.joined(separator: "\n"))\n</svg>\n"
}
func writeLayers(_ dir: String) {
    func srgb(_ h: UInt32) -> String { String(format: "srgb:%.5f,%.5f,%.5f,1.00000", Double(h >> 16 & 255) / 255, Double(h >> 8 & 255) / 255, Double(h & 255) / 255) }
    func versions(_ a: Any, _ b: Any, _ c: Any) -> [[String: Any]] { [["value": a], ["appearance": "dark", "value": b], ["appearance": "tinted", "value": c]] }
    func tile(_ t: Tile) -> [String: Any] { ["linear-gradient": [srgb(t.top), srgb(t.bottom)], "orientation": ["start": ["x": 0.5, "y": 0], "stop": ["x": 0.5, "y": 1]]] }
    try! FileManager.default.createDirectory(atPath: dir + "/Assets", withIntermediateDirectories: true)
    for l in layers { try! svg(l).write(toFile: "\(dir)/Assets/\(l.name).svg", atomically: true, encoding: .utf8) }
    let doc: [String: Any] = [
        "fill-specializations": versions(tile(tiles.light), tile(tiles.dark), tile(tiles.tinted)),
        "groups": [[
            "layers": layers.reversed().map { l -> [String: Any] in           // front first
                ["name": l.name, "image-name": l.name + ".svg", "glass": false,
                 "fill-specializations": versions(["solid": srgb(l.light)], ["solid": srgb(l.dark)], ["solid": srgb(l.tinted)])] },
            "shadow": ["kind": "neutral", "opacity": 0], "translucency": ["enabled": false, "value": 0]] as [String: Any]],
        "supported-platforms": ["squares": ["macOS"]]]
    try! JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: URL(fileURLWithPath: dir + "/icon.json"))
}

let out = CommandLine.arguments[2]
switch CommandLine.arguments[1] {
case "iconset":
    for size in [16, 32, 128, 256, 512] { for scale in [1, 2] { let px = size * scale
        png(px, px, "\(out)/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png") { $0.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024); paint($0, tiles.light) { $0.light } } } }
case "layers": writeLayers(out)
case "giraffe":
    // a one-colour silhouette with the spots and eye cut out, like the symbols on macOS's drive icons
    png(1024, 1024, out) { ctx in
        for l in layers { ctx.setBlendMode(["spots", "eye"].contains(l.name) ? .clear : .normal)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1)); for q in l.paths { ctx.addPath(q); ctx.fillPath() } } }
default:
    png(1536, 512, out) { ctx in ctx.scaleBy(x: 0.5, y: 0.5)
        paint(ctx, tiles.light) { $0.light }; ctx.translateBy(x: 1024, y: 0); paint(ctx, tiles.dark) { $0.dark }; ctx.translateBy(x: 1024, y: 0); paint(ctx, tiles.tinted) { $0.tinted } }
}
