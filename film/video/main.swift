import AppKit
import CoreText

// Usage Bloom — product film renderer.
// Draws every frame with Core Graphics (the Touch Bar shots use the app's real ArtRenderer)
// and streams raw RGBA to stdout for ffmpeg. No frames touch the disk.
//
//   film --film            → 1920×1080 RGBA frames, 30 fps, 34 s
//   film --still T out.png → one frame at time T
//   film --barloop         → seamless 12 s loop of the full Touch Bar strip, 2008×60 RGBA

// MARK: - stubs required by Usage.swift / Art.swift

func log(_ msg: String) {}
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
var iconDir: URL? { URL(fileURLWithPath: root + "/Resources/icons") }

let W: CGFloat = 1920, H: CGFloat = 1080
let FPS: CGFloat = 30
let DURATION: CGFloat = 34

// MARK: - math

func clamp(_ x: CGFloat, _ a: CGFloat = 0, _ b: CGFloat = 1) -> CGFloat { min(b, max(a, x)) }
func seg(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { clamp((t - a) / (b - a)) }
func lerp(_ a: CGFloat, _ b: CGFloat, _ f: CGFloat) -> CGFloat { a + (b - a) * f }
func eOut(_ x: CGFloat) -> CGFloat { 1 - pow(1 - clamp(x), 3) }
func eIn(_ x: CGFloat) -> CGFloat { pow(clamp(x), 3) }
func eInOut(_ x: CGFloat) -> CGFloat { let x = clamp(x); return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
func eBack(_ x: CGFloat) -> CGFloat { let x = clamp(x), c1: CGFloat = 1.70158, c3 = c1 + 1; return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2) }
func eExpo(_ x: CGFloat) -> CGFloat { x >= 1 ? 1 : 1 - pow(2, -10 * clamp(x)) }
/// 0 → 1 over [a, a+fi], hold, 1 → 0 over [b-fo, b]
func window(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat, fi: CGFloat = 0.5, fo: CGFloat = 0.5) -> CGFloat {
    min(seg(t, a, a + fi), 1 - seg(t, b - fo, b))
}
let golden: CGFloat = .pi * (3 - sqrt(5))

struct Rand { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF) } }

// MARK: - colour

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func cg(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [CGFloat((v >> 16) & 0xff) / 255, CGFloat((v >> 8) & 0xff) / 255, CGFloat(v & 0xff) / 255, a])!
}
func mixc(_ a: UInt32, _ b: UInt32, _ f: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    func ch(_ v: UInt32, _ s: UInt32) -> CGFloat { CGFloat((v >> s) & 0xff) / 255 }
    let f = clamp(f)
    return CGColor(colorSpace: srgb, components: [lerp(ch(a, 16), ch(b, 16), f), lerp(ch(a, 8), ch(b, 8), f), lerp(ch(a, 0), ch(b, 0), f), alpha])!
}
let INK: UInt32 = 0x0A0A0D, CREAM: UInt32 = 0xF4ECDF, EMBER: UInt32 = 0xE4572E, GOLD: UInt32 = 0xF2B705
let COBALT: UInt32 = 0x2F5BEA, VIRIDIAN: UInt32 = 0x1F8A70, CORAL: UInt32 = 0xFF6B5B, LILAC: UInt32 = 0xA78BFA
let STONE: UInt32 = 0x8A847A, MINT: UInt32 = 0x7FD8BE

// MARK: - type

func loadFont(_ file: String) -> CTFontDescriptor {
    let url = URL(fileURLWithPath: root + "/film/fonts/" + file) as CFURL
    guard let d = (CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor])?.first else { fatalError("font \(file)") }
    return d
}
let fBold = loadFont("Geist-Bold.ttf"), fSemi = loadFont("Geist-SemiBold.ttf"), fMed = loadFont("Geist-Medium.ttf")
let fReg = loadFont("Geist-Regular.ttf"), fMono = loadFont("GeistMono-Medium.ttf"), fSerif = loadFont("InstrumentSerif-Regular.ttf")
let fItal = loadFont("InstrumentSerif-Italic.ttf")

struct TB { let line: CTLine; let width, ascent, descent: CGFloat }
var tbCache: [String: TB] = [:]
func tb(_ runs: [(String, CTFontDescriptor, CGFloat, CGColor)], kern: CGFloat = 0) -> TB {
    let key = runs.map { "\($0.0)|\(ObjectIdentifier($0.1 as AnyObject).hashValue)|\($0.2)|\($0.3.components ?? [])" }.joined(separator: "§") + "k\(kern)"
    if let hit = tbCache[key] { return hit }
    let s = NSMutableAttributedString()
    for (text, d, size, color) in runs {
        let font = CTFontCreateWithFontDescriptor(d, size, nil)
        s.append(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): kern * size,
        ]))
    }
    let line = CTLineCreateWithAttributedString(s)
    var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
    let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l))
    let r = TB(line: line, width: w, ascent: a, descent: d)
    tbCache[key] = r
    return r
}
func tb(_ s: String, _ d: CTFontDescriptor, _ size: CGFloat, _ c: CGColor, kern: CGFloat = 0) -> TB { tb([(s, d, size, c)], kern: kern) }

func drawText(_ ctx: CGContext, _ t: TB, _ x: CGFloat, _ y: CGFloat, align: CGFloat = 0.5, alpha: CGFloat = 1) {
    guard alpha > 0.001 else { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x - t.width * align, y: y)
    CTLineDraw(t.line, ctx)
    ctx.restoreGState()
}

/// Masked line reveal: text rises out of an invisible slot and leaves upward.
func reveal(_ ctx: CGContext, _ t: TB, _ x: CGFloat, _ y: CGFloat, align: CGFloat = 0.5, p: CGFloat, q: CGFloat = 0) {
    guard p > 0, q < 1 else { return }
    let e = eOut(p), h = t.ascent + t.descent
    let x0 = x - t.width * align
    ctx.saveGState()
    ctx.clip(to: CGRect(x: x0 - 40, y: y - t.descent - 6, width: t.width + 80, height: h + 14))
    let dy = -(1 - e) * h * 1.08 + eIn(q) * h * 1.1
    drawText(ctx, t, x, y + dy, align: align, alpha: min(1, p * 2.2) * (1 - eIn(q) * 0.6))
    ctx.restoreGState()
}

/// Word-by-word reveal of a sentence made of styled words.
// MARK: - images

func loadCG(_ path: String) -> CGImage? {
    guard let img = NSImage(contentsOfFile: path) else { return nil }
    var r = CGRect(origin: .zero, size: img.size)
    return img.cgImage(forProposedRect: &r, context: nil, hints: nil)
}
let providerImage: [Provider: CGImage] = Dictionary(uniqueKeysWithValues: Provider.allCases.map {
    ($0, loadCG(root + "/Resources/icons/\($0.iconName).png")!)
})
func symbol(_ name: String, _ pt: CGFloat, weight: NSFont.Weight = .regular) -> CGImage? {
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: pt, weight: weight)) else { return nil }
    var r = CGRect(origin: .zero, size: img.size)
    return img.cgImage(forProposedRect: &r, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scaleByX: 4, byY: 4))])
}
func drawSymbol(_ ctx: CGContext, _ img: CGImage?, center: CGPoint, height: CGFloat, color: CGColor) {
    guard let img else { return }
    let w = height * CGFloat(img.width) / CGFloat(img.height)
    let r = CGRect(x: center.x - w / 2, y: center.y - height / 2, width: w, height: height)
    ctx.saveGState()
    ctx.clip(to: r, mask: img)
    ctx.setFillColor(color)
    ctx.fill(r)
    ctx.restoreGState()
}

func appIcon(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    drawAppIcon(size: CGFloat(px), in: c)
    NSGraphicsContext.restoreGraphicsState()
    return c.makeImage()!
}
let iconImage = appIcon(512)
func glow(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ color: UInt32, _ a: CGFloat) {
    guard a > 0.002 else { return }
    let g = CGGradient(colorsSpace: srgb, colors: [cg(color, a), cg(color, a * 0.35), cg(color, 0)] as CFArray, locations: [0, 0.45, 1])!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
}

func arc(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, from: CGFloat, frac: CGFloat, width: CGFloat, color: CGColor) {
    guard frac > 0.001 else { return }
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(color)
    ctx.addArc(center: c, radius: r, startAngle: from, endAngle: from - frac * 2 * .pi, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - the Touch Bar (real renderer, offscreen at a fixed scale)

final class Bar {
    let scale: CGFloat
    let r = ArtRenderer(width: 550, iconDir: iconDir)
    let ctx: CGContext
    init(scale: CGFloat) {
        self.scale = scale
        ctx = CGContext(data: nil, width: Int(550 * scale), height: Int(30 * scale), bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
    }
    func image() -> CGImage {
        ctx.clear(CGRect(x: 0, y: 0, width: 550, height: 30))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        r.draw(in: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }
}

func win(_ left: Double, _ pace: Double, _ dur: Double) -> Window { Window(left: left, reset: Date().addingTimeInterval(pace * dur), duration: dur) }
func meter(_ h: Double, _ hp: Double, _ wk: Double, _ wp: Double, cursor: Bool = false) -> Meter {
    var m = Meter(); m.h = win(h, hp, 18000); m.wk = win(wk, wp, 604800)
    if cursor { m.tags = ("CUR", "OTH") }
    return m
}
enum State { case live, tooFast, wilt, bloom }
func snapshot(_ state: State) -> Snapshot {
    var m = meter(78, 0.51, 46, 0.44)
    switch state {
    case .live: break
    case .tooFast: m = meter(31, 0.74, 34, 0.62)
    case .wilt: m = meter(6, 0.45, 18, 0.4)
    case .bloom: m = meter(100, 1, 100, 1)
    }
    return [.claude: m, .codex: meter(61, 0.34, 82, 0.697),
            .cursor: meter(42, 0.35, 67, 0.35, cursor: true), .gemini: meter(88, 0.72, 73, 0.55)]
}
let syms = (x: symbol("xmark", 15, weight: .bold), chevron: symbol("chevron.compact.left", 22, weight: .medium),
            sun: symbol("sun.max.fill", 15), vol: symbol("speaker.wave.2.fill", 15), mute: symbol("speaker.slash.fill", 15),
            cam: symbol("camera.fill", 15))

/// Full 13" Touch Bar strip, 1004 × 30 pt, drawn at `s` px per pt with its lower-left corner at `o`.
func drawStrip(_ ctx: CGContext, art: CGImage, o: CGPoint, s: CGFloat, alpha: CGFloat = 1) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    func R(_ x: CGFloat, _ w: CGFloat, _ y: CGFloat = 0, _ h: CGFloat = 30) -> CGRect { CGRect(x: o.x + x * s, y: o.y + y * s, width: w * s, height: h * s) }
    // glass
    ctx.setFillColor(cg(0x000000))
    ctx.addPath(CGPath(roundedRect: R(-6, 1016, -3, 36), cornerWidth: 9 * s, cornerHeight: 9 * s, transform: nil)); ctx.fillPath()
    // close box
    let cx = CGPoint(x: o.x + 32 * s, y: o.y + 15 * s)
    ctx.setFillColor(cg(0x9A9AA0)); ctx.fillEllipse(in: CGRect(x: cx.x - 11 * s, y: cx.y - 11 * s, width: 22 * s, height: 22 * s))
    drawSymbol(ctx, syms.x, center: cx, height: 10 * s, color: cg(0x1C1C1E))
    // esc
    let key = cg(0x353538)
    ctx.setFillColor(key); ctx.addPath(CGPath(roundedRect: R(64, 56), cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil)); ctx.fillPath()
    drawText(ctx, tb("esc", fReg, 11.5 * s, cg(0xFFFFFF, 0.92)), o.x + 92 * s, o.y + 11 * s)
    // art
    ctx.interpolationQuality = .high
    ctx.draw(art, in: R(122, 550))
    // control strip
    ctx.setFillColor(key)
    ctx.addPath(CGPath(roundedRect: R(702, 22), cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil)); ctx.fillPath()
    drawSymbol(ctx, syms.chevron, center: CGPoint(x: o.x + 713 * s, y: o.y + 15 * s), height: 16 * s, color: cg(0xFFFFFF, 0.9))
    for (i, sym) in [syms.sun, syms.vol, syms.mute, syms.cam].enumerated() {
        let x = 726 + CGFloat(i) * 70
        ctx.setFillColor(key)
        ctx.addPath(CGPath(roundedRect: R(x, 68), cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil)); ctx.fillPath()
        drawSymbol(ctx, sym, center: CGPoint(x: o.x + (x + 34) * s, y: o.y + 15 * s), height: 13 * s, color: cg(0xFFFFFF, 0.92))
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

// MARK: - Cinematography

let full = CGRect(x: 0, y: 0, width: W, height: H)
let peach: UInt32 = 0xFF985C
let touchCut = CommandLine.arguments.contains("--touch")
let panelImage = loadCG(root + "/media/panel.png")!
let settingsImage = loadCG(root + "/film/build/settings.png")!
let battery = symbol("battery.75", 26), wifi = symbol("wifi", 26)
let desktop = symbol("menubar.rectangle", 32)
let grain = sheet(1080) { c in
    var rng = Rand(s: 707)
    for _ in 0..<85000 {
        let x = rng.next() * 1000 - 500, y = rng.next() * 1000 - 500
        c.setFillColor(cg(rng.next() < 0.5 ? 0 : 0xFFFFFF, rng.next() * 0.12))
        c.fill(CGRect(x: x, y: y, width: 1, height: 1))
    }
}

func box(_ c: CGContext, _ r: CGRect, _ radius: CGFloat, _ color: CGColor, shadow: Bool = false) {
    c.saveGState()
    if shadow { c.setShadow(offset: CGSize(width: 0, height: -24), blur: 68, color: cg(0, 0.68)) }
    c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    c.setFillColor(color)
    c.fillPath()
    c.restoreGState()
}

func matte(_ c: CGContext, _ t: CGFloat, amount: CGFloat = 1) {
    c.setFillColor(cg(night))
    c.fill(full)
    glow(c, CGPoint(x: 720, y: 675), 840, 0x593639, 0.2)
    meadow(c, t, strength: amount)
}

func line(_ c: CGContext, _ words: String, _ italic: String, _ y: CGFloat, size: CGFloat = 108, p: CGFloat = 1, q: CGFloat = 0, x: CGFloat = 960, align: CGFloat = 0.5) {
    let title = tb([(words, fSemi, size, cg(paper)), (italic, fItal, size * 1.14, cg(peach))], kern: -0.045)
    reveal(c, title, x, y, align: align, p: p, q: q)
}

func sub(_ c: CGContext, _ words: String, _ y: CGFloat, p: CGFloat = 1, q: CGFloat = 0, x: CGFloat = 960, align: CGFloat = 0.5) {
    reveal(c, tb(words, fReg, 43, cg(paper, 0.81), kern: -0.025), x, y, align: align, p: p, q: q)
}

func cursor(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, click: CGFloat) {
    c.saveGState()
    c.translateBy(x: x, y: y)
    if click > 0 && click < 1 {
        let r = 75 * eOut(click)
        c.setLineWidth(4)
        c.setStrokeColor(cg(paper, 1 - click))
        c.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
    }
    let scale = 1 - 0.21 * sin(.pi * clamp(click * 2))
    c.scaleBy(x: scale, y: scale)
    c.addLines(between: [CGPoint.zero, CGPoint(x: 2, y: -58), CGPoint(x: 16, y: -44), CGPoint(x: 27, y: -66),
                         CGPoint(x: 36, y: -61), CGPoint(x: 25, y: -40), CGPoint(x: 45, y: -40)])
    c.closePath()
    c.setLineJoin(.round)
    c.setFillColor(cg(0x131311))
    c.setStrokeColor(cg(0xFFFFFF))
    c.setLineWidth(3)
    c.drawPath(using: .fillStroke)
    c.restoreGState()
}

final class Film {
    let wide = Bar(scale: 4)
    let close = Bar(scale: 10)
    let garden = MenuGarden(iconDir: iconDir)
    let icons = MenuMeters.loadIcons(iconDir)
    private var previous = State.live
    let levels: [CGFloat] = [0.78, 0.61, 0.42, 0.88]
    let colors: [UInt32] = [0xFF935E, 0x5CDEAA, 0x80C9FF, 0xB996FF]
    let styles: [MeterStyle] = [.rings, .garden, .bloom, .bars, .numbers]

    init() {
        apply(.live)
        for _ in 0..<100 { wide.r.step(1 / FPS); close.r.step(1 / FPS) }
    }

    func apply(_ state: State) {
        let data = snapshot(state)
        wide.r.apply(data)
        close.r.apply(data, providers: [.claude])
        close.r.width = 180
        garden.apply(data, prefs: Preferences())
        previous = state
    }

    func advance(_ t: CGFloat) {
        let state: State = !touchCut ? .live : (t < 18 ? .live : t < 20 ? .tooFast : t < 22 ? .wilt : t < 24 ? .bloom : .live)
        if state != previous { apply(state) }
        wide.r.step(1 / FPS)
        close.r.step(1 / FPS)
        if Int((t * FPS).rounded()) % 5 == 0 { garden.step(Provider.allCases) }
    }

    func frame(_ c: CGContext, _ t: CGFloat, _ index: Int) {
        advance(t)
        c.saveGState()
        c.interpolationQuality = .high
        switch t {
        case ..<4: problem(c, t)
        case ..<7: signature(c, t, end: false)
        case ..<12:
            if touchCut { keyboard(c, t) } else { glance(c, t) }
        case ..<18:
            if touchCut { detail(c, t) } else { dropdown(c, t) }
        case ..<24:
            if touchCut { detail(c, t) } else { customize(c, t) }
        case ..<30: duet(c, t)
        default: signature(c, t, end: true)
        }
        c.restoreGState()
        c.draw(grain, in: full)
        // Three match cuts use a spinning, growing print as a physical wipe.
        for beat: CGFloat in [4, 7, 12, 24, 30] where abs(t - beat) < 0.34 {
            let u = (t - beat) / 0.34
            let r = 1620 * (1 - abs(u)) * (1 - abs(u))
            let plate = beat == 7 || beat == 24 ? lilac : flame
            if r > 5 {
                let x = W / 2 + 1300 * u, y = H / 2 - 320 * u
                inkDot(c, x, y, 0.82 * r, cg(night))
                plate.printOn(c, x: x, y: y, radius: r, time: u * 7)
            }
        }
    }

    func problem(_ c: CGContext, _ t: CGFloat) {
        matte(c, t, amount: 0.15)
        let hit = seg(t, 1.5, 1.84)
        let collapse = eIn(seg(t, 2.8, 3.92))
        let shake = 14 * sin((t - 1.5) * 68) * (1 - hit) * (t > 1.5 ? 1 : 0)
        c.translateBy(x: shake, y: -collapse * 340)
        let text = "One more prompt."
        let n = min(text.count, 3 + Int(t * 13))
        let typed = tb(String(text.prefix(n)), fSemi, 117, cg(paper), kern: -0.055)
        if t < 1.5 {
            drawText(c, typed, W / 2, 683)
            c.setFillColor(cg(peach))
            c.fill(CGRect(x: W / 2 + typed.width / 2 + 14, y: 675, width: 7, height: 101))
        } else {
            line(c, "", "Limit reached.", 657, size: 176, p: 0.5 + hit)
            sub(c, "You were almost done.", 543, p: seg(t, 1.87, 2.42))
        }
        for i in 0..<4 {
            let f = CGFloat(i), p = Provider.allCases[i]
            let x = 960 + (f - 1.5) * (254 - 135 * collapse)
            let center = CGPoint(x: x, y: 363 - 24 * hit)
            let r: CGFloat = 87
            arc(c, center, r, from: .pi / 2, frac: 1, width: 13, color: cg(colors[i], 0.19))
            let quota = levels[i] * (1 - eInOut(seg(t, 0.16 * f, 1.48 + 0.08 * f)))
            arc(c, center, r, from: .pi / 2, frac: quota, width: 13, color: cg(colors[i]))
            if let icon = providerImage[p] {
                c.draw(icon, in: CGRect(x: x - 53, y: center.y - 53, width: 106, height: 106))
            }
            reveal(c, tb(p.shortName, fMed, 29, cg(paper, 0.84)), x, center.y - 147, p: seg(t, 0.12 * f, 0.42 + 0.12 * f), q: collapse)
        }
    }

    func signature(_ c: CGContext, _ t: CGFloat, end: Bool) {
        let s = t - (end ? 30 : 4)
        c.setFillColor(cg(night))
        c.fill(full)
        meadow(c, t, open: 0.4 + 0.6 * eOut(seg(s, 0, 1.4)))
        let z = 163 * eBack(seg(s, 0.12, 0.97))
        if z > 0 { c.draw(iconImage, in: CGRect(x: 960 - z / 2, y: 688, width: z, height: z)) }
        line(c, "Usage ", "Bloom", 489, size: 145, p: seg(s, 0.12, 0.97))
        let text = end ? "Free for Mac   ·   Open source" : (touchCut ? "Your AI limits on the Touch Bar." : "Your AI limits in the Mac menu bar.")
        sub(c, text, 371, p: seg(s, 0.47, 1.15))
        if end {
            reveal(c, tb("bloom.vulnsocial.com", fMed, 50, cg(peach), kern: -0.025), 960, 214, p: seg(s, 0.91, 1.61))
        }
    }

    func menu(_ c: CGContext, style: MeterStyle, x: CGFloat, y: CGFloat, scale: CGFloat, labels: Bool = true, system: Bool = false) {
        var prefs = Preferences()
        prefs.style = style
        prefs.numbers = labels
        let row = MenuMeters(snapshot: snapshot(.live), prefs: prefs, icons: icons, dark: true, garden: garden)
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.scaleBy(x: scale, y: scale)
        c.translateBy(x: -row.width / 2, y: -10)
        if system {
            box(c, CGRect(x: -420, y: -7, width: row.width + 840, height: 34), 0, cg(0x17171E, 0.95))
            drawSymbol(c, battery, center: CGPoint(x: row.width + 28, y: 10), height: 13.5, color: cg(0xFFFFFF))
            if scale < 4 {
                drawSymbol(c, wifi, center: CGPoint(x: row.width + 58, y: 10), height: 13, color: cg(0xFFFFFF))
                drawText(c, tb("9:41", fSemi, 13.5, cg(0xFFFFFF)), row.width + 93, 5)
                drawText(c, tb("Window      Help", fMed, 13.5, cg(0xFFFFFF)), -80, 5)
            } else {
                drawText(c, tb("Help", fMed, 13.5, cg(0xFFFFFF)), -29, 5)
            }
        } else {
            box(c, CGRect(x: -13, y: -7, width: row.width + 26, height: 34), 9, cg(0xF4EEFF, 0.35), shadow: true)
            box(c, CGRect(x: -12.7, y: -6.7, width: row.width + 25.4, height: 33.4), 8.7, cg(0x18181C))
        }
        row.draw(in: c)
        c.restoreGState()
    }

    func glance(_ c: CGContext, _ t: CGFloat) {
        textile(c, t)
        c.setFillColor(cg(night, 0.7))
        c.fill(full)
        let p = eOut(seg(t, 7, 8.1))
        let q = eInOut(seg(t, 10.9, 12))
        let y = 502 - (1 - p) * 117 + q * 475
        line(c, "Four quotas. ", "One glance.", 787, size: 102, p: seg(t, 7.1, 7.9), q: seg(t, 10.62, 11.22))
        menu(c, style: .rings, x: 960, y: y, scale: 5.55 - q * 2.65, system: true)
        for (i, provider) in Provider.allCases.enumerated() {
            let x = 960 + (CGFloat(i) - 1.5) * 59 * 5.55
            let start = 7.71 + CGFloat(i) * 0.33
            let f = eOut(seg(t, start, start + 0.49)) * (1 - seg(t, 10.6, 11))
            c.setFillColor(cg(colors[i], f))
            c.fill(CGRect(x: x - 1, y: y - 148, width: 2, height: 38 * f))
            reveal(c, tb(provider.shortName, fMed, 42, cg(colors[i]), kern: -0.025), x, y - 216, p: f)
        }
        if t > 10 {
            let pos = eInOut(seg(t, 10, 10.85))
            cursor(c, 1590 - pos * 900, y - 360 + pos * 316, click: seg(t, 10.8, 11.35))
        }
    }

    func dropdown(_ c: CGContext, _ t: CGFloat) {
        matte(c, t, amount: 0.18)
        let u = eOut(seg(t, 12, 12.65)), v = eInOut(seg(t, 14.74, 15.48))
        let panel = v < 0.5 ? panelImage : settingsImage
        let h = 878 + 18 * sin(t * 1.2)
        let w = h * CGFloat(panel.width) / CGFloat(panel.height)
        let x = 1369 + 149 * (1 - u)
        menu(c, style: .rings, x: 1242, y: 1026, scale: 2.8, system: true)
        let r = CGRect(x: x - w / 2, y: 945 - h - 170 * (1 - u), width: w, height: h)
        box(c, r.insetBy(dx: -1.5, dy: -1.5), 30, cg(0x77777D), shadow: true)
        c.saveGState()
        c.addPath(CGPath(roundedRect: r, cornerWidth: 29, cornerHeight: 29, transform: nil))
        c.clip()
        c.draw(panel, in: r)
        c.restoreGState()
        let a: CGFloat = 174
        if t < 15.04 {
            let q = seg(t, 14.54, 15.02)
            line(c, "See what’s", "", 625, size: 104, p: seg(t, 12.08, 12.65), q: q, x: a, align: 0)
            line(c, "", "left.", 486, size: 151, p: seg(t, 12.23, 12.9), q: q, x: a, align: 0)
            sub(c, "And when it resets.", 345, p: seg(t, 12.6, 13.34), q: q, x: a, align: 0)
        } else {
            line(c, "Choose your", "", 616, size: 100, p: seg(t, 15, 15.61), x: a, align: 0)
            line(c, "", "providers.", 465, size: 137, p: seg(t, 15.09, 15.8), x: a, align: 0)
            sub(c, "Pick the window you care about.", 343, p: seg(t, 15.35, 16.08), x: a, align: 0)
        }
        let to = eInOut(seg(t, 13.53, 14.87)), down = eInOut(seg(t, 15.43, 16.4))
        cursor(c, 1527 + to * 86 - 50 * down, 642 + to * 253 - 162 * down, click: seg(t, 14.89, 15.45))
    }

    func customize(_ c: CGContext, _ t: CGFloat) {
        matte(c, t, amount: 0.23)
        let i = min(4, Int((t - 18) / 1.2 + 0.0001))
        let style = styles[i]
        let subtime = (t - 18) - CGFloat(i) * 1.2
        let z = 0.9 + 0.1 * eBack(seg(subtime, 0, 0.41))
        let size: CGFloat = style == .garden ? 4 : style == .bars ? 4.8 : 5.65
        line(c, "Make it ", "yours.", 766, size: 108, p: seg(t, 18, 18.53))
        menu(c, style: style, x: 960, y: 500, scale: z * size)
        for (j, mode) in styles.enumerated() {
            let x = 960 + CGFloat(j - 2) * 257
            let selected = i == j
            drawText(c, tb(mode.rawValue, selected ? fSemi : fMed, 42, cg(selected ? peach : paper, selected ? 1 : 0.61), kern: -0.035), x, 218)
            if selected {
                let lineWidth = eOut(seg(subtime, 0, 0.31)) * 102
                box(c, CGRect(x: x - lineWidth / 2, y: 183, width: lineWidth, height: 4), 2, cg(peach))
            }
        }
    }

    func keyboard(_ ctx: CGContext, _ time: CGFloat) {
        matte(ctx, time, amount: 0.45)
        let t = time + 10
        let z = 0.94 + 0.20 * eInOut(seg(time, 7, 12))
        ctx.saveGState()
        ctx.translateBy(x: 960, y: 510 - 335 * (1 - eOut(seg(time, 7, 7.77))))
        ctx.scaleBy(x: z, y: z)
        ctx.translateBy(x: -960, y: -560)
        // deck
        let deck = CGRect(x: -200, y: -400, width: W + 400, height: 1080)
        let dg = CGGradient(colorsSpace: srgb, colors: [cg(0x313236), cg(0x232427), cg(0x18191B)] as CFArray, locations: [0, 0.35, 1])!
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: deck, cornerWidth: 60, cornerHeight: 60, transform: nil)); ctx.clip()
        ctx.drawLinearGradient(dg, start: CGPoint(x: 0, y: deck.maxY), end: CGPoint(x: 0, y: deck.minY), options: [])
        ctx.setFillColor(cg(0xFFFFFF, 0.10)); ctx.fill(CGRect(x: deck.minX, y: deck.maxY - 2, width: deck.width, height: 2))
        ctx.restoreGState()
        // hinge shadow
        let hg = CGGradient(colorsSpace: srgb, colors: [cg(0, 0.0), cg(0, 0.55)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(hg, start: CGPoint(x: 0, y: deck.maxY - 60), end: CGPoint(x: 0, y: deck.maxY), options: [])
        // strip
        let s: CGFloat = 1.72
        let o = CGPoint(x: W / 2 - 502 * s, y: 560 - 15 * s)
        drawStrip(ctx, art: wide.image(), o: o, s: s)
        // keys
        let rows: [[String]] = [["~", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "delete"],
                                ["tab", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "\\"]]
        let unit: CGFloat = 1004 * s / 14.6
        for (ri, row) in rows.enumerated() {
            var x = o.x - 6 * s
            let y = o.y - 30 - CGFloat(ri + 1) * (unit * 0.98)
            for (ki, k) in row.enumerated() {
                let wide = (ri == 0 && ki == row.count - 1) || (ri == 1 && ki == 0)
                let w = (wide ? unit * 1.55 : unit) - 12
                let r = CGRect(x: x, y: y, width: w, height: unit * 0.98 - 12)
                ctx.setFillColor(cg(0x0D0D0F)); ctx.addPath(CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
                ctx.setStrokeColor(cg(0xFFFFFF, 0.05)); ctx.setLineWidth(1.5)
                ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.strokePath()
                let label = tb(k, fMed, k.count > 1 ? 17 : 24, cg(0xD8D8DC, 0.8))
                if k.count > 1 { drawText(ctx, label, ri == 0 ? r.maxX - 16 : r.minX + 16, r.minY + 16, align: ri == 0 ? 1 : 0) }
                else { drawText(ctx, label, r.midX, r.midY - 8) }
                x += w + 12
            }
        }
        let kf = CGGradient(colorsSpace: srgb, colors: [cg(INK, 0), cg(INK, 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(kf, start: CGPoint(x: 0, y: o.y - 60), end: CGPoint(x: 0, y: o.y - 330), options: .drawsAfterEndLocation)
        // section labels above the strip
        for (i, name) in ["CLAUDE", "CODEX", "CURSOR", "GEMINI"].enumerated() {
            let zx = o.x + (122 + CGFloat(i) * 138 + 67) * s
            let p = seg(t, 17.7 + CGFloat(i) * 0.25, 18.4 + CGFloat(i) * 0.25)
            ctx.setStrokeColor(cg(CREAM, 0.35 * p)); ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: zx, y: o.y + 30 * s + 12)); ctx.addLine(to: CGPoint(x: zx, y: o.y + 30 * s + 12 + 30 * eOut(p))); ctx.strokePath()
            reveal(ctx, tb(name, fMono, 17, cg(CREAM, 0.7), kern: 0.16), zx, o.y + 30 * s + 54, p: p)
        }

        ctx.restoreGState()
        line(ctx, "Right above ", "the keys.", 806, size: 111, p: seg(time, 7.06, 7.8))
    }

    func detail(_ c: CGContext, _ t: CGFloat) {
        matte(c, t, amount: 0.29)
        let zoom = 0.83 + 0.17 * eOut(seg(t, 12.03, 12.83))
        let w = 1458 * zoom, h = w / 6
        let frame = CGRect(x: 960 - w / 2, y: 530 - h / 2, width: w, height: h)
        box(c, frame.insetBy(dx: -14, dy: -14), 59, cg(0), shadow: true)
        let art = close.image().cropping(to: CGRect(x: 0, y: 0, width: 180 * close.scale, height: 30 * close.scale))!
        c.draw(art, in: frame)
        let cues: [(CGFloat, String, String, String)] = [
            (12, "The ", "vine.", "How much of your five-hour window is left."),
            (15, "The ", "band.", "The wider strip shows your weekly balance."),
            (18, "Ahead of ", "pace?", "Watch the sun turn coral."),
            (20, "Running ", "low?", "The flower wilts below 15%."),
            (22, "A fresh ", "window.", "Watch it bloom again.")
        ]
        let i = cues.lastIndex { $0.0 <= t } ?? 0
        let (start, first, second, caption) = cues[i]
        let end = i + 1 < cues.count ? cues[i + 1].0 : 24
        let q = seg(t, end - 0.38, end)
        line(c, first, second, 811, size: 125, p: seg(t, start, start + 0.5), q: q)
        sub(c, caption, 223, p: seg(t, start + 0.1, start + 0.61), q: q)
        if i < 2 {
            let focusX: CGFloat = i == 0 ? 107 : 55
            let px = frame.minX + w * focusX / 180
            let py = frame.midY + (i == 0 ? 8 : -34)
            let radius = 55 + 17 * sin(t * 3)
            c.setStrokeColor(cg(paper, 0.7 * (1 - q) * seg(t, start + 0.32, start + 0.85)))
            c.setLineWidth(2.4)
            c.strokeEllipse(in: CGRect(x: px - radius, y: py - radius, width: 2 * radius, height: 2 * radius))
        }
    }

    func duet(_ c: CGContext, _ t: CGFloat) {
        matte(c, t, amount: 0.29)
        let move = eOut(seg(t, 24, 24.76)), lower = eOut(seg(t, 25, 25.82))
        let a = seg(t, 26.47, 27)
        line(c, "Menu Bar ", "or Touch Bar.", 835, size: 100, p: move, q: a)
        line(c, "Or use ", "both.", 835, size: 108, p: seg(t, 27, 27.61))
        menu(c, style: .garden, x: 960 - 1900 * (1 - move), y: 624, scale: 3.86)
        let bar = wide.image()
        let rect = CGRect(x: 190 + (1 - lower) * 1970, y: 314, width: 1540, height: 84)
        box(c, rect.insetBy(dx: -16, dy: -15), 30, cg(0x565658), shadow: true)
        box(c, rect.insetBy(dx: -14, dy: -13), 28, cg(0))
        c.draw(bar, in: rect)
        sub(c, "One app. The same readings.", 137, p: seg(t, 27.23, 28))
    }
}
// MARK: - output

func makeFrameContext(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func emit(_ ctx: CGContext) {
    let n = ctx.bytesPerRow * ctx.height
    FileHandle.standardOutput.write(Data(bytesNoCopy: ctx.data!, count: n, deallocator: .none))
}

let args = CommandLine.arguments
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }


// Standalone product stills use the same physical proportions and sample readings as the films.
if let subject = arg("--poster"), let path = args.last {
    let film = Film()
    let c = makeFrameContext(Int(W), Int(H))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    c.interpolationQuality = .high
    matte(c, 3, amount: 0.94)
    c.draw(iconImage, in: CGRect(x: 893, y: 838, width: 134, height: 134))
    line(c, "Usage ", "Bloom", 704, size: 125)
    let subtitle: String
    switch subject {
    case "menu": subtitle = "Your AI limits in the Mac menu bar."
    case "touch": subtitle = "A garden above the keys."
    default: subtitle = "Menu bar, Touch Bar, or both."
    }
    sub(c, subtitle, 606)
    if subject != "touch" {
        film.menu(c, style: .rings, x: 960, y: 440, scale: 4.0)
    }
    if subject == "menu" {
        film.menu(c, style: .garden, x: 960, y: 264, scale: 2.72)
    } else {
        let frame = CGRect(x: 344, y: 230, width: 1232, height: 67.2)
        box(c, frame.insetBy(dx: -14, dy: -14), 28, cg(0x605E66), shadow: true)
        box(c, frame.insetBy(dx: -12, dy: -12), 26, cg(0))
        c.draw(film.wide.image(), in: frame)
        if subject == "touch" {
            let img = film.close.image().cropping(to: CGRect(x: 0, y: 0, width: 1800, height: 300))!
            c.draw(img, in: CGRect(x: 489, y: 368, width: 942, height: 157))
        }
    }
    drawText(c, tb("bloom.vulnsocial.com", fMed, 34, cg(paper, 0.90), kern: -0.02), 960, 111)
    c.draw(grain, in: full)
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}

if let path = arg("--pocket") {
    let c = makeFrameContext(1170, 1455)
    c.scaleBy(x: 3, y: 3)
    c.setFillColor(cg(night))
    c.fill(full)
    glow(c, CGPoint(x: 0, y: 330), 180, 0xFF601C, 0.11)
    glow(c, CGPoint(x: 385, y: 250), 165, 0xA16DEA, 0.16)
    fern(c, -22, 342, 144, 0.06)
    fern(c, 408, 259, 140, -0.22, mirror: true)
    flame.printOn(c, x: -8, y: 340, radius: 78, time: 3)
    azure.printOn(c, x: -6, y: 254, radius: 49, time: -3)
    lilac.printOn(c, x: 398, y: 263, radius: 72, time: 1.5)
    fern(c, 355, 87, 74, -2.7)
    mint.printOn(c, x: 390, y: 153, radius: 34, time: 3)
    c.draw(grain, in: CGRect(x: 0, y: 0, width: 390, height: 485))
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}

if let path = arg("--meadow") ?? arg("--textile") {
    let c = makeFrameContext(2880, 1620)
    c.scaleBy(x: 1.5, y: 1.5)
    if args.contains("--meadow") { matte(c, 3) } else { textile(c, 3) }
    c.draw(grain, in: full)
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}
if args.contains("--film") || arg("--still") != nil {
    let film = Film()
    let ctx = makeFrameContext(Int(W), Int(H))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    if let st = arg("--still").flatMap(Double.init), let out = args.last {
        let target = Int(CGFloat(st) * FPS)
        for i in 0..<target { film.advance(CGFloat(i) / FPS) }
        film.frame(ctx, CGFloat(target) / FPS, target)
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    } else {
        let start = Double(arg("--from") ?? "0") ?? 0
        let total = Int(DURATION * FPS)
        for i in 0..<total {
            let t = CGFloat(i) / FPS
            if Double(t) < start { film.advance(t); continue }
            autoreleasepool {
                film.frame(ctx, t, i)
                emit(ctx)
            }
            if i % 150 == 0 { FileHandle.standardError.write(Data("frame \(i)/\(total)\n".utf8)) }
        }
    }
    exit(0)
}

if args.contains("--barloop") {
    // Seamless loop: render L + F seconds and cross-fade the tail into the head.
    let s: CGFloat = 2, L: CGFloat = 12, F: CGFloat = 0.8
    let bar = Bar(scale: 4)
    bar.r.apply(snapshot(.live))
    for _ in 0..<240 { bar.r.step(1 / FPS) }
    let w = Int(1004 * s), h = Int(30 * s)
    let ctx = makeFrameContext(w, h)
    let total = Int((L + F) * FPS), fade = Int(F * FPS), loop = Int(L * FPS)
    var head: [Data] = []
    func cue(_ t: CGFloat) -> State { t < 3 ? .live : t < 5.5 ? .tooFast : t < 8 ? .wilt : t < 10 ? .bloom : .live }
    var last = State.live
    for i in 0..<total {
        let t = CGFloat(i) / FPS
        let st = cue(t)
        if st != last { bar.r.apply(snapshot(st)); last = st }
        bar.r.step(1 / FPS)
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(cg(0)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        drawStrip(ctx, art: bar.image(), o: CGPoint(x: 0, y: 0), s: s)
        let n = ctx.bytesPerRow * h
        let cur = Data(bytes: ctx.data!, count: n)
        if i < fade { head.append(cur); continue }
        if i >= loop {
            let f = CGFloat(i - loop) / CGFloat(fade)
            var mixd = cur
            let hd = head[i - loop]
            mixd.withUnsafeMutableBytes { (m: UnsafeMutableRawBufferPointer) in
                hd.withUnsafeBytes { (hb: UnsafeRawBufferPointer) in
                    let mp = m.bindMemory(to: UInt8.self), hp = hb.bindMemory(to: UInt8.self)
                    for j in 0..<n { mp[j] = UInt8(CGFloat(mp[j]) * (1 - f) + CGFloat(hp[j]) * f) }
                }
            }
            FileHandle.standardOutput.write(mixd)
        } else {
            FileHandle.standardOutput.write(cur)
        }
    }
    exit(0)
}

FileHandle.standardError.write(Data("usage: film --film [--touch] | --still T out.png | --barloop | --meadow path | --textile path\n".utf8))
exit(1)
