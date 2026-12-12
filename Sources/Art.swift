import AppKit

// Abstract-botanical Touch Bar art.
//
// References: Matisse cut-out fronds (background), Delaunay simultaneous-
// contrast discs (behind each logo), Klimt "Tree of Life" curls (vine), Vogel
// phyllotaxis / golden angle (flower seeds), Kusama dots (pollen, fallen seeds).
//
// Data encoding per provider:
//   WK band  thick translucent band       → weekly quota remaining
//   H vine   vine growing along the band  → 5-hour quota remaining; its flower
//            dances, sheds pollen in proportion to what is left, wilts < 15 %
//   used     the rest of the track, strewn with fallen seeds → what you've spent
//   ☀ / ☾    sundial pace markers: where you'd be if you spread usage evenly
//            over the window (H = sun above the track, WK = moon below it).
//            They glow coral when you're ahead of pace (spending too fast).
//   MO       Cursor's monthly billing cycle (no 5h/weekly window exists)

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
            blue: CGFloat(v & 0xff) / 255, alpha: a)
}

extension NSColor {
    func a(_ x: CGFloat) -> CGColor { withAlphaComponent(max(0, min(1, x))).cgColor }
    func mix(_ o: NSColor, _ f: CGFloat) -> NSColor {
        (usingColorSpace(.sRGB) ?? self).blended(withFraction: max(0, min(1, f)), of: o.usingColorSpace(.sRGB) ?? o) ?? self
    }
}

struct Palette {
    let deep, band, band2, vine, petal, petal2, leaf, accent: NSColor
}

extension Provider {
    var palette: Palette { Provider.palettes[rawValue] }
    private static let palettes: [Palette] = Provider.allCases.map { $0.makePalette() }
    private func makePalette() -> Palette {
        switch self {
        case .claude: // ember — Matisse "The Snail" hot oranges with teal contrast
            return Palette(deep: hex(0x1E0905), band: hex(0xE4572E), band2: hex(0xF2B705), vine: hex(0xFF9A3C),
                           petal: hex(0xFFD2A8), petal2: hex(0xFF6A2B), leaf: hex(0x7FB069), accent: hex(0x2A9D8F))
        case .codex: // moss — Haeckel greens with bone white
            return Palette(deep: hex(0x06140F), band: hex(0x10A37F), band2: hex(0x9BE15D), vine: hex(0xD9F99D),
                           petal: hex(0xF1FAEE), petal2: hex(0xB7E4C7), leaf: hex(0x52B788), accent: hex(0xE76F51))
        case .cursor: // ice — O'Keeffe white bloom, Klimt pale blue
            return Palette(deep: hex(0x07121C), band: hex(0x5FB8D9), band2: hex(0x7A9CC6), vine: hex(0xE6F7FF),
                           petal: hex(0xFFFFFF), petal2: hex(0xA8E6FF), leaf: hex(0x8FD3C9), accent: hex(0xC9A227))
        case .gemini: // aurora — af Klint blue/violet with mint
            return Palette(deep: hex(0x0E0824), band: hex(0x5B3CF0), band2: hex(0x3BC9DB), vine: hex(0xA78BFA),
                           petal: hex(0x7CFFCB), petal2: hex(0xC4B5FD), leaf: hex(0x7CFFCB), accent: hex(0xFFD166))
        }
    }
}

private struct Mote { var x, y, vx, vy, life, maxLife, size: CGFloat; var tint: Int }
private struct Ripple { var x, y, age: CGFloat }

private final class Section {
    var h: CGFloat = 0, wk: CGFloat = 0, hPace: CGFloat = -1, wkPace: CGFloat = -1
    var tH: CGFloat = 0, tWK: CGFloat = 0, tHPace: CGFloat = -1, tWKPace: CGFloat = -1
    var hasH = false, hasWK = false, monthly = false, hasData = false
    var labelH = "—", labelWK = "—", tagH = "H", tagWK = "WK"
    var motes: [Mote] = []
    var ripples: [Ripple] = []
    var spawn: CGFloat = 0
    var tip = CGPoint.zero
    var hop: CGFloat = 0 // little celebratory hop/spin
}

/// Small deterministic RNG so offscreen renders are reproducible.
private struct LCG { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF) } }

final class ArtRenderer {
    var width: CGFloat
    let height: CGFloat = 30
    var showsLabels = true
    private(set) var time: CGFloat = 0
    private var sections: [Provider: Section] = Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0, Section()) })
    private(set) var visible: [Provider] = [.claude, .cursor, .gemini]
    private var rng = LCG(s: 0x5EED)
    private var icons: [Provider: NSImage] = [:]
    let gap: CGFloat = 4
    private var imageCache: [String: CGImage] = [:]
    private var targetSpace: CGColorSpace?
    private var gradientCache: [CGColor: CGGradient] = [:]
    private var linearCache: [String: CGGradient] = [:]

    init(width: CGFloat, iconDir: URL?) {
        self.width = width
        for p in Provider.allCases {
            if let dir = iconDir, let img = NSImage(contentsOf: dir.appendingPathComponent("\(p.iconName).png")) { icons[p] = img }
        }
    }

    // MARK: data

    func apply(_ snap: Snapshot, providers: [Provider]? = nil) {
        visible = providers ?? Provider.allCases.filter { $0 != .codex || snap[$0] != nil }
        for p in Provider.allCases {
            let m = snap[p] ?? Meter(), s = sections[p]!
            s.hasData = m.hasData
            if let mo = m.mo, m.h == nil {
                s.monthly = true; s.hasH = true; s.hasWK = true
                s.tH = CGFloat(mo.current) / 100; s.tWK = s.tH
                s.tHPace = -1; s.tWKPace = mo.pace.map { CGFloat($0) } ?? -1
                s.labelH = "\(Int(mo.current.rounded()))"
            } else {
                s.monthly = false
                s.tagH = m.tags.0; s.tagWK = m.tags.1
                s.hasH = m.h != nil; s.hasWK = m.wk != nil
                let newH = CGFloat(m.h?.current ?? 0) / 100
                if newH > s.tH + 0.2 { s.hop = 1 } // quota came back → the plant celebrates
                s.tH = newH
                s.tWK = CGFloat(m.wk?.current ?? 0) / 100
                s.tHPace = m.h?.pace.map { CGFloat($0) } ?? -1
                s.tWKPace = m.wk?.pace.map { CGFloat($0) } ?? -1
                s.labelH = m.h.map { "\(Int($0.current.rounded()))" } ?? "—"
                s.labelWK = m.wk.map { "\(Int($0.current.rounded()))" } ?? "—"
            }
        }
    }

    /// Whole points so cached layers blit 1:1 without resampling.
    private var zone: CGFloat { floor((width - gap * CGFloat(visible.count - 1)) / CGFloat(max(1, visible.count))) }

    func tap(at x: CGFloat, y: CGFloat) -> Provider? {
        guard !visible.isEmpty else { return nil }
        let idx = max(0, min(visible.count - 1, Int(x / (zone + gap))))
        let p = visible[idx]
        sections[p]!.ripples.append(Ripple(x: x, y: y, age: 0))
        sections[p]!.hop = 1
        return p
    }

    func settle() {
        for s in sections.values {
            s.h = s.tH
            s.wk = s.tWK
            s.hPace = s.tHPace
            s.wkPace = s.tWKPace
            s.hop = 0
        }
    }

    // MARK: simulation

    func step(_ dt: CGFloat) {
        time += dt
        let k = 1 - exp(-dt * 2.2)
        for (i, p) in Provider.allCases.enumerated() {
            let s = sections[p]!
            s.h += (s.tH - s.h) * k
            s.wk += (s.tWK - s.wk) * k
            s.hPace = s.tHPace < 0 ? -1 : (s.hPace < 0 ? s.tHPace : s.hPace + (s.tHPace - s.hPace) * k)
            s.wkPace = s.tWKPace < 0 ? -1 : (s.wkPace < 0 ? s.tWKPace : s.wkPace + (s.tWKPace - s.wkPace) * k)
            s.hop = max(0, s.hop - dt * 0.9)
            for j in s.ripples.indices { s.ripples[j].age += dt * 1.4 }
            s.ripples.removeAll { $0.age >= 1 }
            if s.hasData && visible.contains(p) {
                s.spawn += dt * (0.6 + 9 * s.h)
                while s.spawn >= 1 {
                    s.spawn -= 1
                    let life = 1.4 + rng.next() * 1.8
                    s.motes.append(Mote(x: s.tip.x, y: s.tip.y, vx: 3 + rng.next() * 9, vy: 2 + rng.next() * 7,
                                        life: life, maxLife: life, size: 0.5 + rng.next() * 1.2, tint: Int(rng.next() * 3)))
                }
            }
            for j in s.motes.indices {
                s.motes[j].life -= dt
                s.motes[j].x += s.motes[j].vx * dt
                s.motes[j].y += s.motes[j].vy * dt
                s.motes[j].vx += sin(time * 1.3 + CGFloat(j) + CGFloat(i)) * dt * 4
                s.motes[j].vy -= dt * 1.5
            }
            s.motes.removeAll { $0.life <= 0 }
            if s.motes.count > 120 { s.motes.removeFirst(s.motes.count - 120) }
        }
    }

    // MARK: drawing

    func draw(in ctx: CGContext) {
        if let cs = ctx.colorSpace, cs != targetSpace { targetSpace = cs; imageCache.removeAll() }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if visible.isEmpty {
            let label = NSAttributedString(string: "Usage Bloom   ·   Waiting for readings", attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.lightGray])
            label.draw(at: CGPoint(x: (width - label.size().width) / 2, y: 8))
            return
        }
        let z = zone
        for (i, p) in visible.enumerated() {
            let r = CGRect(x: CGFloat(i) * (z + gap), y: 0.5, width: z, height: height - 1)
            drawSection(ctx, p, sections[p]!, r)
        }
    }

    private func drawSection(_ ctx: CGContext, _ p: Provider, _ s: Section, _ r: CGRect) {
        let pal = p.palette, t = time
        let seed = CGFloat(p.rawValue) * 2.7
        ctx.saveGState()
        let shell = CGPath(roundedRect: r, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.addPath(shell); ctx.clip()

        // 1–2 · ground, Matisse fronds and Kusama dots: slow-moving, so redrawn ~8×/s
        let scale = max(1, ctx.userSpaceToDeviceSpaceTransform.a)
        ctx.draw(slowLayer(p, s, r, scale: scale), in: r)

        // 3 · Delaunay discs behind the logo
        let lc = CGPoint(x: r.minX + 14.5, y: r.midY)
        for k in 0..<3 {
            let fk = CGFloat(k)
            let rad = 12.5 - fk * 3.2
            let dir: CGFloat = k % 2 == 0 ? 1 : -1
            let a0 = t * (0.45 + 0.25 * fk) * dir + fk * 1.3
            ctx.setLineWidth(2.0); ctx.setLineCap(.round)
            ctx.setStrokeColor([pal.band, pal.accent, pal.band2][k].a(0.55))
            ctx.addArc(center: lc, radius: rad, startAngle: a0, endAngle: a0 + .pi * (0.9 + 0.3 * s.wk), clockwise: false)
            ctx.strokePath()
        }
        if let img = icons[p] {
            let icon = cached("icon-\(p.rawValue)", size: CGSize(width: 17, height: 17), scale: scale) { _ in
                img.draw(in: CGRect(x: 0, y: 0, width: 17, height: 17), from: .zero, operation: .sourceOver, fraction: 0.95)
            }
            ctx.draw(icon, in: CGRect(x: lc.x - 8.5, y: lc.y - 8.5, width: 17, height: 17))
        }

        // 4 · the meter track
        let labelW: CGFloat = showsLabels ? (s.monthly ? 28 : 33) : 0
        let bx = r.minX + 31, bw = max(5, r.width - 31 - labelW - (showsLabels ? 18 : 10))  // room for a full bloom before the labels
        let cy = r.midY - 0.5
        let track = CGRect(x: bx, y: cy - 6, width: bw, height: 12)
        let trackPath = CGPath(roundedRect: track, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(trackPath); ctx.setFillColor(NSColor.white.a(0.035)); ctx.fillPath()

        // used so far: fallen seeds settling on the spent part of the track
        let usedFrom = bx + bw * (s.hasWK ? s.wk : 0)
        if usedFrom < bx + bw - 1 {
            ctx.saveGState()
            ctx.addPath(trackPath); ctx.clip()
            ctx.clip(to: CGRect(x: usedFrom, y: track.minY, width: bx + bw - usedFrom, height: track.height))
            let seeds = cached("used-\(p.rawValue)-\(Int(bw))", size: track.size, scale: scale) { c in
                c.setFillColor(pal.petal2.mix(NSColor(white: 0.5, alpha: 1), 0.5).a(0.07)); c.fill(CGRect(origin: .zero, size: track.size))
                var g = LCG(s: UInt64(p.rawValue + 7) &* 977)
                for k in 0..<Int(bw / 2.2) {
                    let x = g.next() * bw, yy = 1.2 + g.next() * (track.height - 2.4), sz = 0.7 + g.next() * 1.3, tw = g.next()
                    c.setFillColor((k % 3 == 0 ? pal.band : pal.petal2).mix(NSColor(white: 0.45, alpha: 1), 0.45).a(0.16 + 0.14 * tw))
                    c.fillEllipse(in: CGRect(x: x, y: yy, width: sz, height: sz))
                }
            }
            ctx.setAlpha(0.8 + 0.2 * sin(t * 0.9 + seed)) // slow breathing instead of per-dot twinkle
            ctx.draw(seeds, in: track)
            ctx.restoreGState()
        }
        ctx.addPath(CGPath(roundedRect: track.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.setStrokeColor(pal.band.a(0.25)); ctx.setLineWidth(0.5); ctx.strokePath()

        // WK band (remaining weekly / monthly)
        if s.hasWK {
            let ww = max(6, bw * s.wk)
            let band = CGRect(x: bx, y: cy - 6, width: ww, height: 12)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: band, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.clip()
            linear(ctx, [pal.band.a(0.32), pal.band2.a(0.50)], from: CGPoint(x: bx, y: cy), to: CGPoint(x: bx + ww, y: cy))
            // Hobbs-style flow streaks moving through the weekly band
            for j in 0..<5 {
                let fj = CGFloat(j)
                let path = CGMutablePath()
                var x = bx
                path.move(to: CGPoint(x: x, y: cy - 4.5 + fj * 2.3))
                while x <= bx + ww {
                    path.addLine(to: CGPoint(x: x, y: cy - 4.5 + fj * 2.3 + 1.1 * sin(x * 0.07 - t * 1.6 + fj * 1.7)))
                    x += 3
                }
                ctx.addPath(path); ctx.setStrokeColor(pal.petal.a(0.09 + 0.03 * fj)); ctx.setLineWidth(0.6); ctx.strokePath()
            }
            let sx = bx + fract(t * 0.18 + seed) * (ww + 30) - 15
            radial(ctx, CGPoint(x: sx, y: cy), 14, [pal.petal.a(0.22), pal.petal.a(0)])
            ctx.restoreGState()
            radial(ctx, CGPoint(x: bx + ww - 2, y: cy), 9, [pal.band2.a(0.35), pal.band2.a(0)])
            if s.wk < 0.15 { // nearly gone → soft red pulse
                ctx.addPath(trackPath)
                ctx.setStrokeColor(hex(0xFF4D4D).a(0.25 + 0.25 * sin(t * 3))); ctx.setLineWidth(0.8); ctx.strokePath()
            }
        }

        // H vine with leaves and Klimt curls
        let wilt = s.hasH ? max(0, min(1, (0.15 - s.h) / 0.15)) : 1
        let L = s.hasH && !s.monthly ? max(3, bw * s.h) : (s.monthly ? max(3, bw * s.h) : 0)
        var pts: [CGPoint] = []
        if L > 0 {
            var x: CGFloat = 0
            while x <= L {
                let env = min(1, x / 10) * min(1, (L - x + 4) / 10)
                pts.append(CGPoint(x: bx + x, y: cy + 2.4 * env * sin(x * 0.12 - t * 2.3 + seed)))
                x += 2.5
            }
            if pts.count == 1 { pts.append(CGPoint(x: bx + L, y: cy)) }
            let vine = CGMutablePath(); vine.addLines(between: pts)
            let vineCol = pal.vine.mix(NSColor(white: 0.45, alpha: 1), wilt * 0.6)
            ctx.addPath(vine); ctx.setStrokeColor(vineCol.a(0.20)); ctx.setLineWidth(4.2); ctx.setLineCap(.round); ctx.strokePath()
            ctx.addPath(vine); ctx.setStrokeColor(vineCol.a(0.95)); ctx.setLineWidth(1.5); ctx.strokePath()

            var node = 0
            var d: CGFloat = 9
            while d < L - 7 {
                let pt = pts[min(pts.count - 1, Int(d / 2.5))]
                let side: CGFloat = node % 2 == 0 ? 1 : -1
                if node % 3 == 2 {
                    curl(ctx, at: CGPoint(x: pt.x, y: pt.y + side * 2.5), side: side, t: t + CGFloat(node), color: pal.accent.mix(.white, 0.2))
                } else {
                    let ang = side * (1.0 + 0.28 * sin(t * 2.1 + CGFloat(node) * 0.9)) - wilt * side * 0.8
                    leaf(ctx, at: pt, angle: ang, len: 5.2 - wilt * 1.5, color: pal.leaf.mix(NSColor(white: 0.4, alpha: 1), wilt * 0.6))
                }
                node += 1
                d += 10.5
            }
        }

        // 5 · sundial pace markers (where you'd ideally be)
        if s.hPace >= 0 && !s.monthly { paceMarker(ctx, x: bx + bw * s.hPace, cy: cy, up: true, behind: s.h < s.hPace - 0.02, pal: pal) }
        if s.wkPace >= 0 { paceMarker(ctx, x: bx + bw * s.wkPace, cy: cy, up: s.monthly, behind: s.wk < s.wkPace - 0.02, pal: pal) }

        // 6 · the flower: phyllotaxis bloom that dances on the H tip
        let hopY = sin(s.hop * .pi) * 3.5
        let bob = (1.0 - wilt) * 1.2 * sin(t * 3.1 + seed) + hopY
        let tipBase = pts.last ?? CGPoint(x: bx + 3, y: cy)
        s.tip = CGPoint(x: tipBase.x, y: tipBase.y + bob - wilt * 2)
        if s.hasData { flower(ctx, s, pal, wilt: wilt) }

        for m in s.motes {
            let a = (m.life / m.maxLife) * (0.85 - wilt * 0.5)
            ctx.setFillColor([pal.petal, pal.petal2, pal.accent][m.tint % 3].a(a))
            ctx.fillEllipse(in: CGRect(x: m.x - m.size / 2, y: m.y - m.size / 2, width: m.size, height: m.size))
        }
        for rp in s.ripples {
            ctx.setStrokeColor(pal.petal.a(0.8 * (1 - rp.age))); ctx.setLineWidth(1)
            let rr = 4 + rp.age * 40
            ctx.strokeEllipse(in: CGRect(x: rp.x - rr, y: rp.y - rr, width: rr * 2, height: rr * 2))
        }

        // 7 · labels: H / WK (or MO for Cursor)
        guard showsLabels else { ctx.restoreGState(); return }
        let lx = r.maxX - labelW - 4
        if !s.hasData {
            label("", "…", at: CGPoint(x: lx, y: r.midY - 5.5), w: labelW, pal: pal, big: true, ctx: ctx)
        } else if s.monthly {
            label("MO", s.labelH, at: CGPoint(x: lx, y: r.midY - 6), w: labelW, pal: pal, big: true, ctx: ctx)
        } else {
            label(s.tagH, s.labelH, at: CGPoint(x: lx, y: r.midY + 0.5), w: labelW, pal: pal, big: false, ctx: ctx)
            label(s.tagWK, s.labelWK, at: CGPoint(x: lx, y: r.midY - 10.5), w: labelW, pal: pal, big: false, ctx: ctx)
        }
        ctx.restoreGState()
    }

    private struct SlowLayer { var image: CGImage; var time: CGFloat; var size: CGSize; var scale: CGFloat }
    private var slowLayers: [Provider: SlowLayer] = [:]

    private func slowLayer(_ p: Provider, _ s: Section, _ sectionRect: CGRect, scale: CGFloat) -> CGImage {
        if let l = slowLayers[p], l.size == sectionRect.size, l.scale == scale, abs(time - l.time) < 0.125 { return l.image }
        let pal = p.palette, t = time
        let seed = CGFloat(p.rawValue) * 2.7
        let r = CGRect(origin: .zero, size: sectionRect.size)
        let pw = Int((r.width * scale).rounded(.up)), ph = Int((r.height * scale).rounded(.up))
        let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                            space: targetSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        // 1 · ground: deep colour field
        let ground = cached("ground-\(p.rawValue)-\(Int(r.width))", size: r.size, scale: scale) { c in
            self.linear(c, [pal.deep.a(1), pal.deep.mix(.black, 0.55).a(1)], from: CGPoint(x: 0, y: 0), to: CGPoint(x: r.width, y: 0), key: "ground\(p.rawValue)")
        }
        ctx.draw(ground, in: CGRect(origin: .zero, size: r.size))

        // 2 · Matisse cut-out fronds drifting behind everything
        for k in 0..<5 {
            let fk = CGFloat(k)
            let cx = r.minX + r.width * (0.08 + 0.22 * fk) + 7 * sin(t * 0.17 + fk * 1.9 + seed)
            let cy = r.midY + (k % 2 == 0 ? 7 : -8) + 3 * sin(t * 0.23 + fk + seed)
            let col = [pal.band, pal.accent, pal.band2, pal.leaf][k % 4]
            let path = frond(center: CGPoint(x: cx, y: cy), rx: 15 + 5 * sin(fk + seed), ry: 5.5,
                             rot: 0.4 * sin(t * 0.11 + fk * 2 + seed) + (k % 2 == 0 ? 0.35 : -0.3),
                             lobes: 4 + k % 3, depth: 0.28, phase: t * 0.6 + fk)
            ctx.addPath(path); ctx.setFillColor(col.a(0.09 + 0.04 * s.wk)); ctx.fillPath()
        }

        // Kusama dot field, faint twinkle
        for k in 0..<14 {
            let fk = CGFloat(k)
            let x = r.minX + fract(sin(fk * 12.9898 + seed) * 43758.5) * r.width
            let y = r.minY + 2 + fract(sin(fk * 78.233 + seed) * 12345.6) * (r.height - 4)
            let a = 0.05 + 0.12 * (0.5 + 0.5 * sin(t * (0.7 + fk * 0.13) + fk))
            ctx.setFillColor(pal.petal.a(a)); ctx.fillEllipse(in: CGRect(x: x, y: y, width: 0.9, height: 0.9))
        }

        let img = ctx.makeImage()!
        slowLayers[p] = SlowLayer(image: img, time: time, size: sectionRect.size, scale: scale)
        return img
    }

    /// A gnomon: thin stem with a sun (H, above) or crescent moon (WK, below).
    private func paceMarker(_ ctx: CGContext, x: CGFloat, cy: CGFloat, up: Bool, behind: Bool, pal: Palette) {
        let t = time
        let pulse = behind ? 0.78 + 0.22 * sin(t * 4) : 1  // never fades below ~55 %
        let col = behind ? hex(0xFF7A6B) : (up ? hex(0xFFE29A) : hex(0xE8ECFF))
        let dir: CGFloat = up ? 1 : -1
        ctx.setLineCap(.round)
        ctx.setStrokeColor(col.a(0.85 * pulse)); ctx.setLineWidth(0.8)
        ctx.move(to: CGPoint(x: x, y: cy - 5 * dir)); ctx.addLine(to: CGPoint(x: x, y: cy + 8.5 * dir)); ctx.strokePath()
        let head = CGPoint(x: x, y: cy + 10.5 * dir)
        radial(ctx, head, 5, [col.a(0.45 * pulse), col.a(0)])
        if up {
            ctx.setFillColor(col.a(pulse)); ctx.fillEllipse(in: CGRect(x: head.x - 1.6, y: head.y - 1.6, width: 3.2, height: 3.2))
            for k in 0..<6 { // tiny rays
                let a = CGFloat(k) / 6 * 2 * .pi + t * 0.8
                ctx.move(to: CGPoint(x: head.x + cos(a) * 2.3, y: head.y + sin(a) * 2.3))
                ctx.addLine(to: CGPoint(x: head.x + cos(a) * 3.2, y: head.y + sin(a) * 3.2))
            }
            ctx.setLineWidth(0.5); ctx.strokePath()
        } else {
            let moon = CGMutablePath()
            moon.addEllipse(in: CGRect(x: head.x - 1.9, y: head.y - 1.9, width: 3.8, height: 3.8))
            ctx.saveGState()
            ctx.addPath(moon); ctx.clip()
            ctx.setFillColor(col.a(pulse)); ctx.fill(CGRect(x: head.x - 2, y: head.y - 2, width: 4, height: 4))
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(x: head.x - 0.4, y: head.y - 0.9, width: 3.8, height: 3.8))
            ctx.restoreGState()
        }
    }

    private func flower(_ ctx: CGContext, _ s: Section, _ pal: Palette, wilt: CGFloat) {
        let t = time, c = s.tip
        let h = s.hasH ? s.h : 0
        let R = 3.0 + 4.0 * h
        let petals = 5 + Int((3 * h).rounded())
        let spin = t * 0.55 + s.hop * 4
        let petalCol = pal.petal.mix(NSColor(white: 0.5, alpha: 1), wilt * 0.65)
        let petalCol2 = pal.petal2.mix(NSColor(white: 0.4, alpha: 1), wilt * 0.65)
        radial(ctx, c, R * 2.4, [pal.petal.a((0.28 + 0.1 * sin(t * 2)) * (1 - wilt * 0.7)), pal.petal.a(0)])
        for k in 0..<petals {
            var ang = CGFloat(k) / CGFloat(petals) * 2 * .pi + spin
            if wilt > 0 { ang += (-CGFloat.pi / 2 - ang).remainder(dividingBy: 2 * .pi) * wilt * 0.75 }
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: ang)
            let len = R * (1 + 0.08 * sin(t * 2.6 + CGFloat(k)))
            let petal = CGMutablePath()
            petal.move(to: CGPoint(x: R * 0.2, y: 0))
            petal.addQuadCurve(to: CGPoint(x: len, y: 0), control: CGPoint(x: len * 0.6, y: len * 0.42))
            petal.addQuadCurve(to: CGPoint(x: R * 0.2, y: 0), control: CGPoint(x: len * 0.6, y: -len * 0.42))
            ctx.addPath(petal)
            ctx.setFillColor((k % 2 == 0 ? petalCol : petalCol2).a(0.92)); ctx.fillPath()
            ctx.restoreGState()
        }
        let core = R * 0.42
        ctx.setFillColor(pal.accent.mix(pal.deep, 0.25).a(1))
        ctx.fillEllipse(in: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2))
        let seeds = 6 + Int(16 * h)
        for i in 0..<seeds { // Vogel: n · 137.508°
            let fi = CGFloat(i)
            let a = fi * 2.39996 + t * 0.4
            let rr = core * 0.85 * sqrt(fi / CGFloat(seeds))
            ctx.setFillColor(pal.petal.a(0.9))
            ctx.fillEllipse(in: CGRect(x: c.x + cos(a) * rr - 0.3, y: c.y + sin(a) * rr - 0.3, width: 0.6, height: 0.6))
        }
    }

    private func leaf(_ ctx: CGContext, at p: CGPoint, angle: CGFloat, len: CGFloat, color: NSColor) {
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y); ctx.rotate(by: angle)
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addQuadCurve(to: CGPoint(x: len, y: 0), control: CGPoint(x: len * 0.5, y: len * 0.45))
        path.addQuadCurve(to: .zero, control: CGPoint(x: len * 0.5, y: -len * 0.45))
        ctx.addPath(path); ctx.setFillColor(color.a(0.88)); ctx.fillPath()
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: len * 0.85, y: 0))
        ctx.setStrokeColor(NSColor.black.a(0.35)); ctx.setLineWidth(0.35); ctx.strokePath()
        ctx.restoreGState()
    }

    private func curl(_ ctx: CGContext, at p: CGPoint, side: CGFloat, t: CGFloat, color: NSColor) {
        let path = CGMutablePath()
        var th: CGFloat = 0
        let rot = 0.4 * sin(t * 1.4)
        while th < 3.2 * .pi {
            let rr = (0.25 + 0.27 * th) * 0.9
            let pt = CGPoint(x: p.x + cos(th * side + rot) * rr, y: p.y + sin(th * side + rot) * rr)
            if th == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            th += 0.25
        }
        ctx.addPath(path); ctx.setStrokeColor(color.a(0.85)); ctx.setLineWidth(0.6); ctx.strokePath()
    }

    private func label(_ tag: String, _ value: String, at o: CGPoint, w: CGFloat, pal: Palette, big: Bool, ctx: CGContext) {
        let scale = max(1, ctx.userSpaceToDeviceSpaceTransform.a)
        let h: CGFloat = big ? 14 : 11
        let img = cached("label-\(tag)-\(value)-\(big)-\(Int(w))-\(pal.petal2.hashValue)", size: CGSize(width: w + 2, height: h), scale: scale) { _ in
            self.drawLabel(tag, value, w: w, pal: pal, big: big)
        }
        ctx.draw(img, in: CGRect(x: o.x, y: o.y, width: w + 2, height: h))
    }

    private func drawLabel(_ tag: String, _ value: String, w: CGFloat, pal: Palette, big: Bool) {
        let o = CGPoint.zero
        let tagFont = NSFont.systemFont(ofSize: big ? 8 : 7, weight: .semibold)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: big ? 11 : 9, weight: .semibold)
        let tagStr = NSAttributedString(string: tag, attributes: [.font: tagFont, .foregroundColor: pal.petal2.withAlphaComponent(0.8)])
        let numStr = NSAttributedString(string: value, attributes: [.font: numFont, .foregroundColor: NSColor.white.withAlphaComponent(0.93)])
        tagStr.draw(at: CGPoint(x: o.x, y: o.y + (big ? 1.5 : 1)))
        numStr.draw(at: CGPoint(x: o.x + w - numStr.size().width, y: o.y))
    }

    // MARK: primitives

    private func frond(center c: CGPoint, rx: CGFloat, ry: CGFloat, rot: CGFloat, lobes: Int, depth: CGFloat, phase: CGFloat) -> CGPath {
        var pts: [CGPoint] = []
        let n = 56
        for i in 0..<n {
            let th = CGFloat(i) / CGFloat(n) * 2 * .pi
            let k = 1 + depth * sin(CGFloat(lobes) * th + phase) * abs(sin(th))
            let x = rx * k * cos(th), y = ry * k * sin(th)
            pts.append(CGPoint(x: c.x + x * cos(rot) - y * sin(rot), y: c.y + x * sin(rot) + y * cos(rot)))
        }
        let path = CGMutablePath()
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        path.move(to: mid(pts[n - 1], pts[0]))
        for i in 0..<n { path.addQuadCurve(to: mid(pts[i], pts[(i + 1) % n]), control: pts[i]) }
        path.closeSubpath()
        return path
    }

    private func linear(_ ctx: CGContext, _ cols: [CGColor], from a: CGPoint, to b: CGPoint, key: String? = nil) {
        let g: CGGradient
        if let key, let hit = linearCache[key] { g = hit }
        else {
            guard let made = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cols as CFArray, locations: nil) else { return }
            if let key { linearCache[key] = made }
            g = made
        }
        ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Soft glow: one cached opaque→clear gradient per colour, faded with the context alpha.
    private func radial(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ cols: [CGColor]) {
        guard r > 0, let first = cols.first, first.alpha > 0.003 else { return }
        let base = first.copy(alpha: 1) ?? first
        let g: CGGradient
        if let hit = gradientCache[base] { g = hit }
        else {
            guard let made = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: [base, base.copy(alpha: 0) ?? base] as CFArray, locations: nil) else { return }
            if gradientCache.count > 64 { gradientCache.removeAll() }
            gradientCache[base] = made; g = made
        }
        ctx.saveGState()
        ctx.setAlpha(first.alpha)
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
        ctx.restoreGState()
    }

    /// Renders rarely-changing layers once per pixel scale and reuses them every frame.
    private func cached(_ key: String, size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage {
        let space = targetSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let full = "\(key)@\(scale)"
        if let hit = imageCache[full] { return hit }
        let pw = max(1, Int((size.width * scale).rounded(.up))), ph = max(1, Int((size.height * scale).rounded(.up)))
        let c = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        draw(c)
        NSGraphicsContext.restoreGraphicsState()
        let img = c.makeImage()!
        if imageCache.count > 300 { imageCache.removeAll() } // labels change over a day; keep it bounded
        imageCache[full] = img
        return img
    }
}

private func fract(_ x: CGFloat) -> CGFloat { x - floor(x) }

// MARK: - app icon (rendered from the same vocabulary)

func drawAppIcon(size: CGFloat, in ctx: CGContext) {
    let s = size
    let rect = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shell = CGPath(roundedRect: rect, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)
    ctx.addPath(shell); ctx.setFillColor(hex(0x0B0B10).cgColor); ctx.fillPath()
    ctx.saveGState(); ctx.addPath(shell); ctx.clip()
    let c = CGPoint(x: s / 2, y: s * 0.53)
    let pals = Provider.allCases.map { $0.palette }
    for (k, p) in pals.enumerated() { // Delaunay rings
        ctx.setLineWidth(s * 0.03); ctx.setLineCap(.round)
        ctx.setStrokeColor(p.band.a(0.8))
        let rr = s * (0.37 - 0.045 * CGFloat(k))
        let a0 = CGFloat(k) * 1.7
        ctx.addArc(center: c, radius: rr, startAngle: a0, endAngle: a0 + .pi * 1.2, clockwise: false); ctx.strokePath()
    }
    ctx.setStrokeColor(hex(0x7FB069).cgColor); ctx.setLineWidth(s * 0.025)
    ctx.move(to: CGPoint(x: s / 2, y: s * 0.12)); ctx.addQuadCurve(to: c, control: CGPoint(x: s * 0.42, y: s * 0.3)); ctx.strokePath()
    let petals = 8
    for k in 0..<petals {
        let p = pals[k % 4]
        ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: CGFloat(k) / CGFloat(petals) * 2 * .pi + 0.3)
        let len = s * 0.2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: len * 0.2, y: 0))
        path.addQuadCurve(to: CGPoint(x: len, y: 0), control: CGPoint(x: len * 0.6, y: len * 0.4))
        path.addQuadCurve(to: CGPoint(x: len * 0.2, y: 0), control: CGPoint(x: len * 0.6, y: -len * 0.4))
        ctx.addPath(path); ctx.setFillColor(p.band.mix(p.petal, 0.25).a(0.95)); ctx.fillPath()
        ctx.restoreGState()
    }
    let core = s * 0.075
    ctx.setFillColor(hex(0xF2B705).cgColor); ctx.fillEllipse(in: CGRect(x: c.x - core, y: c.y - core, width: core * 2, height: core * 2))
    for i in 0..<34 {
        let a = CGFloat(i) * 2.39996, rr = core * 0.9 * sqrt(CGFloat(i) / 34)
        ctx.setFillColor(hex(0x1E0905, 0.8).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x + cos(a) * rr - s * 0.004, y: c.y + sin(a) * rr - s * 0.004, width: s * 0.008, height: s * 0.008))
    }
    ctx.restoreGState()
}
