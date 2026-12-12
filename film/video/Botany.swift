import AppKit

// Print plates shared by the films, posters and the home page. Petal veins follow the same
// parametric curves as the silhouette. Staggered layers turn independently around a seed head.
enum Petals {
    static let ember: [UInt32] = [0x46133B, 0xD4252A, 0xFF622B, 0xFFAA55, 0xFFE8A9]
    static let iris: [UInt32] = [0x24104E, 0x5032C4, 0x9766FF, 0xB9AAFF, 0xB6E8FF]
    static let jade: [UInt32] = [0x042536, 0x007070, 0x1ABF91, 0x8CD991, 0xF2E687]
    static let blue: [UInt32] = [0x0D2047, 0x0F4399, 0x2989EF, 0x80CDFF, 0xC6FFDB]
}

let night: UInt32 = 0x0A0A0D
let paper: UInt32 = 0xFFF4DF

func sheet(_ size: Int, drawing: (CGContext) -> Void) -> CGImage {
    let c = makeFrameContext(size, size)
    let half = CGFloat(size) / 2
    c.translateBy(x: half, y: half)
    c.scaleBy(x: half / 500, y: half / 500)
    drawing(c)
    return c.makeImage()!
}

func inkDot(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
    c.setFillColor(color)
    c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

struct FlowerPlate {
    let tiers: [CGImage]
    let face: CGImage

    init(_ palette: [UInt32], count: Int, bend: CGFloat, seed: UInt64) {
        var rng = Rand(s: seed)
        tiers = (0..<3).map { ring in
            sheet(1080) { c in
                let n = count - ring * 3
                let radius: CGFloat = [478, 370, 236][ring]
                for petal in 0..<n {
                    c.saveGState()
                    let phase = 2 * CGFloat.pi * CGFloat(petal) / CGFloat(n)
                    c.rotate(by: phase + 0.09 * CGFloat(ring) + 0.026 * rng.next())
                    c.translateBy(x: 40, y: 0)
                    let len = (radius - 42) * (0.83 + 0.17 * rng.next())
                    let breadth = len * .pi / CGFloat(n) * (0.86 + 0.36 * rng.next())
                    let curve = len * (bend + 0.22 * (rng.next() - 0.5))
                    let skew = 0.08 * len * (rng.next() - 0.5)
                    func vein(_ f: CGFloat) -> CGPath {
                        let path = CGMutablePath()
                        path.move(to: .zero)
                        path.addCurve(to: CGPoint(x: len, y: curve),
                            control1: CGPoint(x: len * 0.51, y: -curve * 0.48 + f * breadth * 0.45),
                            control2: CGPoint(x: len + skew - f * curve * 0.35, y: curve * 0.56 + f * breadth * 1.95))
                        return path
                    }
                    let outline = CGMutablePath()
                    outline.addPath(vein(1))
                    outline.addCurve(to: .zero,
                        control1: CGPoint(x: len + skew + curve * 0.35, y: curve * 0.56 - breadth * 1.95),
                        control2: CGPoint(x: len * 0.51, y: -curve * 0.48 - breadth * 0.45))
                    c.addPath(outline)
                    c.clip()
                    let shade = 0.28 + 0.21 * sin(phase * 3) + 0.29 * rng.next()
                    let colors = [cg(palette[0]), cg(palette[1]), mixc(palette[2], palette[3], shade), cg(palette[3])]
                    let gradient = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: [0,0.36,0.87,1])!
                    c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: len, y: curve), options: [.drawsAfterEndLocation])
                    let lines = 38 - ring * 7
                    for k in 0...lines {
                        let f = CGFloat(k) / CGFloat(lines) * 2 - 1
                        let light = k % 3 != 0
                        c.addPath(vein(f))
                        c.setLineWidth(0.4 + rng.next() * 1.4)
                        c.setStrokeColor(cg(light ? palette[4] : palette[0], (0.09 + 0.26 * rng.next()) * (1 - f * 0.35)))
                        c.strokePath()
                    }
                    for _ in 0..<290 {
                        let r = rng.next()
                        let y = curve * pow(r, 3) + (rng.next() - 0.5) * 2.4 * breadth
                        inkDot(c, r * len, y, 0.35 + rng.next() * 1.1, cg(palette[4], 0.27))
                    }
                    c.restoreGState()
                }
            }
        }
        face = sheet(560) { c in
            inkDot(c, 0, 0, 115, cg(palette[0]))
            inkDot(c, 0, 0, 106, cg(night))
            for i in 0..<121 {
                let a = CGFloat(i) * .pi * 2 / 121
                let len = 99 + 49 * rng.next()
                c.setStrokeColor(cg(palette[3], 0.81))
                c.setLineWidth(1.15)
                c.move(to: CGPoint(x: 62 * cos(a), y: 62 * sin(a)))
                c.addLine(to: CGPoint(x: len * cos(a + 0.15), y: len * sin(a + 0.15)))
                c.strokePath()
                inkDot(c, len * cos(a + 0.15), len * sin(a + 0.15), 2.5 + 2 * rng.next(), cg(palette[4]))
            }
            inkDot(c, 0, 0, 84, cg(night))
            for i in 0..<350 {
                let r = 4.33 * sqrt(CGFloat(i)), a = CGFloat(i) * golden
                inkDot(c, r * cos(a), r * sin(a), 2.75, mixc(palette[1], palette[4], sqrt(r / 83)))
            }
        }
    }

    func printOn(_ c: CGContext, x: CGFloat, y: CGFloat, radius: CGFloat, time: CGFloat, open: CGFloat = 1, tilt: CGFloat = 1) {
        guard open > 0.001 else { return }
        c.saveGState()
        c.translateBy(x: x, y: y)
        c.rotate(by: 0.19 + time * 0.022)
        c.scaleBy(x: tilt, y: 1)
        for i in 0..<4 {
            c.saveGState()
            let scale = eOut(seg(open, CGFloat(i) * 0.08, 1)) * radius
            let f = CGFloat(i)
            c.rotate(by: (1 - open) * (0.65 + 0.26 * f) + sin(time * 0.65 + f) * (0.038 + f * 0.012))
            if scale > 0 { c.draw(i == 3 ? face : tiers[i], in: CGRect(x: -scale, y: -scale, width: 2 * scale, height: 2 * scale)) }
            c.restoreGState()
        }
        c.restoreGState()
    }
}

let flame = FlowerPlate(Petals.ember, count: 18, bend: 0.17, seed: 2)
let lilac = FlowerPlate(Petals.iris, count: 15, bend: -0.22, seed: 3)
let azure = FlowerPlate(Petals.blue, count: 19, bend: 0.12, seed: 9)
let mint = FlowerPlate(Petals.jade, count: 17, bend: -0.1, seed: 37)

/// Curves for the etched, fern-like sprays. One branch is stamped at several scales.
let spray: CGImage = sheet(1360) { c in
    let palette = Petals.jade
    for i in 0..<17 {
        let u = CGFloat(i) / 17
        let start = CGPoint(x: -235 + 410 * u * u, y: -450 + 856 * u)
        let len = 365 * pow(1 - u, 0.57)
        for direction: CGFloat in [-1, 1] {
            c.saveGState()
            c.translateBy(x: start.x, y: start.y)
            c.rotate(by: .pi / 2 - atan(0.96 * u) + direction * (0.84 - 0.35 * u))
            for k in 0...38 {
                let s = CGFloat(k) / 38, f = s * 2 - 1
                c.move(to: .zero)
                c.addCurve(to: CGPoint(x: len, y: -len * direction * 0.22),
                     control1: CGPoint(x: len * 0.19, y: len * (0.15 * f + direction * 0.13)),
                     control2: CGPoint(x: len * 0.8, y: len * (0.09 * f + direction * 0.07)))
                c.setLineWidth(1.1 + (1 - u) * 1.5)
                c.setStrokeColor(mixc(palette[k % 3 == 0 ? 0 : 1], palette[k % 6 == 0 ? 4 : 3], s * 0.42 + 0.5 * u, 0.76))
                c.strokePath()
            }
            c.restoreGState()
        }
    }
    c.setLineWidth(3)
    c.move(to: CGPoint(x: -235, y: -450))
    c.addQuadCurve(to: CGPoint(x: 175, y: 406), control: CGPoint(x: -235, y: -22))
    c.setStrokeColor(cg(0xA7CD88,0.6))
    c.strokePath()
}

func fern(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ a: CGFloat, mirror: Bool = false) {
    c.saveGState()
    c.translateBy(x: x, y: y)
    c.rotate(by: a)
    if mirror { c.scaleBy(x: -1, y: 1) }
    c.draw(spray, in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
    c.restoreGState()
}

func meadow(_ c: CGContext, _ t: CGFloat, strength: CGFloat = 1, open: CGFloat = 1) {
    let sway = 0.06 * sin(t * 0.7)
    c.saveGState()
    c.setAlpha(strength)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    fern(c, 245, 336, 488, -0.19 + sway)
    fern(c, 1828, 750, 403, 0.36 - sway, mirror: true)
    fern(c, 1670, 80, 515, 0.95 + sway, mirror: true)
    fern(c, 250, -15, 352, -1.1 + sway)
    glow(c, CGPoint(x: 70, y: 640), 580, 0xF6521A, 0.17)
    glow(c, CGPoint(x: 1920, y: 370), 625, 0x7950FB, 0.23)
    azure.printOn(c, x: 316, y: 145, radius: 248, time: t * 1.5, open: open, tilt: 0.94)
    lilac.printOn(c, x: 1818, y: 378, radius: 415, time: -t, open: open * 1.1, tilt: 0.9)
    flame.printOn(c, x: 91, y: 560, radius: 391, time: t, open: open)
    mint.printOn(c, x: 1594, y: -45, radius: 218, time: -t, open: open)
    var rng = Rand(s: 613)
    for i in 0..<186 {
        let side = i % 2 == 0
        let f = CGFloat(i)
        let r = 230 + 320 * rng.next()
        let angle = (rng.next() * 2 - 1) * 1.56
        let x = (side ? 76 : 1840) + (side ? 1 : -1) * r * cos(angle) + sin(f + t) * 12
        let y = (side ? 555 : 361) + r * sin(angle) + 18 * cos(f + t * 0.6)
        inkDot(c, x, y, 0.7 + 3.5 * rng.next(), cg(side ? 0xFFBD67 : 0xB9BDFF, 0.32 + 0.36 * rng.next()))
    }
    c.endTransparencyLayer()
    c.restoreGState()
}

func textile(_ c: CGContext, _ t: CGFloat) {
    c.setFillColor(cg(night))
    c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let colors = [Petals.iris, Petals.blue, Petals.jade, Petals.ember]
    for j in 0..<4 {
        let pal = colors[j], index = CGFloat(j)
        for k in 0..<200 {
            let f = CGFloat(k) / 200
            let y = 1050 - index * 328 - 405 * f
            let curl = sin(t * 0.39 + f * 2.3 + index) * 114
            c.move(to: CGPoint(x: -10, y: y - 530 + index * 145))
            c.addCurve(to: CGPoint(x: 1950, y: y + 280 * f + 190 * cos(index * 1.8) + curl),
                       control1: CGPoint(x: 560 + 550 * f, y: y + 1290 - f * 710 + curl),
                       control2: CGPoint(x: 1080 + f * 91, y: y - 1080 + f * 710 - curl))
            c.setStrokeColor(mixc(pal[0], pal[k % 4 == 0 ? 4 : 2], pow(sin(f * .pi), 1.2), k % 6 == 0 ? 0.8 : 0.51))
            c.setLineWidth(k % 6 == 0 ? 1.1 : 3.8)
            c.strokePath()
        }
    }
}
