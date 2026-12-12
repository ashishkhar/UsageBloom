import AppKit

enum Surface: String, CaseIterable, Codable {
    case menu = "Menu Bar", touch = "Touch Bar", both = "Both"
    var usesTouch: Bool { self != .menu }
}

enum MeterStyle: String, CaseIterable, Codable {
    case rings = "Rings", garden = "Garden", bloom = "Blooms", bars = "Bars", numbers = "Numbers"
}

enum FocusWindow: String, CaseIterable, Codable {
    case primary = "Primary", secondary = "Secondary", lowest = "Lowest left"
}

/// Store independent keys so adding a setting won't invalidate existing preferences.
struct Preferences: Equatable {
    var surface: Surface = .menu
    var style: MeterStyle = .rings
    var focus: FocusWindow = .primary
    var numbers = true
    var stacked = true
    var monochrome = false
    var animateGarden = true
    var hideMissing = false
    var enabled = Set(Provider.allCases)
    var fps = 24

    init() {}

    init(defaults d: UserDefaults, supportsTouch: Bool) {
        let previous = d.bool(forKey: "didOfferLogin") ? Surface.both : .menu
        surface = supportsTouch ? Surface(rawValue: d.string(forKey: "surface") ?? "") ?? previous : .menu
        style = MeterStyle(rawValue: d.string(forKey: "meterStyle") ?? "") ?? .rings
        focus = FocusWindow(rawValue: d.string(forKey: "windowFocus") ?? "") ?? .primary
        numbers = !d.bool(forKey: "hideNumbers")
        stacked = !d.bool(forKey: "singleWindowNumbers")
        animateGarden = !d.bool(forKey: "stillGarden")
        monochrome = d.bool(forKey: "monochrome")
        hideMissing = d.bool(forKey: "hideMissing")
        let excluded = Set(d.stringArray(forKey: "excluded") ?? [])
        let included = Set(Provider.allCases.filter { !excluded.contains($0.iconName) })
        if !included.isEmpty { enabled = included }
        if [8, 15, 24, 30].contains(d.integer(forKey: "fps")) { fps = d.integer(forKey: "fps") }
    }

    func save(to d: UserDefaults) {
        d.set(surface.rawValue, forKey: "surface")
        d.set(style.rawValue, forKey: "meterStyle")
        d.set(focus.rawValue, forKey: "windowFocus")
        d.set(!numbers, forKey: "hideNumbers")
        d.set(!stacked, forKey: "singleWindowNumbers")
        d.set(!animateGarden, forKey: "stillGarden")
        d.set(monochrome, forKey: "monochrome")
        d.set(hideMissing, forKey: "hideMissing")
        d.set(Provider.allCases.filter { !enabled.contains($0) }.map(\.iconName), forKey: "excluded")
        d.set(fps, forKey: "fps")
    }

    func visible(in snapshot: Snapshot) -> [Provider] {
        let all = Provider.allCases.filter(enabled.contains)
        return all.filter { !hideMissing || snapshot[$0]?.hasData == true }
    }
}

extension Provider {
    var shortName: String { self == .gemini ? "Gemini" : title }
    var intervals: TimeInterval {
        switch self {
        case .claude: return 60
        case .gemini: return 30
        case .cursor, .codex: return 120
        }
    }
    func ink(dark: Bool) -> NSColor {
        let values: [UInt32] = dark ? [0xFF9561, 0x54DCAA, 0x82C8FF, 0xBEA2FF] : [0xD54C15, 0x007954, 0x136DB2, 0x7546D5]
        return hex(values[rawValue])
    }
}

extension Meter {
    func focused(_ focus: FocusWindow) -> Window? {
        if let mo { return mo }
        switch focus {
        case .primary: return h ?? wk
        case .secondary: return wk ?? h
        case .lowest: return [h, wk].compactMap { $0 }.min { $0.current < $1.current }
        }
    }

    /// Preserve the two physical slots even if one reading is missing.
    /// Cursor's two limits are model pools, not time windows.
    func menuRows(for p: Provider) -> [(String, Window?)] {
        if let mo { return [("MO", mo)] }
        if p == .cursor { return [("CUR", h), ("OTH", wk)] }
        return [(tags.0, h), (tags.1, wk)]
    }

    func rows(for p: Provider) -> [(String, Window?)] {
        if let mo { return [("Monthly", mo)] }
        if p == .cursor { return [("Cursor", h), ("Other", wk)] }
        func label(_ w: Window?, _ fallback: String) -> String {
            guard let duration = w?.duration, duration > 0 else { return fallback }
            if duration == 604800 { return "Weekly" }
            if duration == 18000 { return "5 hours" }
            return duration >= 86400 ? "\(Int(duration / 86400)) days" : "\(Int(duration / 60)) min"
        }
        return [(label(h, p == .codex ? "Primary" : "5 hours"), h),
                (label(wk, p == .codex ? "Second" : "Weekly"), wk)]
    }
}

extension Window {
    var percent: String { "\(Int(current.rounded()))%" }
    var remainingTime: String {
        guard let reset else { return "—" }
        let seconds = reset.timeIntervalSinceNow
        if seconds <= 0 { return "Reset" }
        let minutes = max(1, Int(ceil(seconds / 60)))
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

/// One variable-length item. Drawn on data or appearance changes, never on the Touch Bar timer.
/// Art and glyphs use point coordinates so the same renderer works on Retina and in the films.
struct MenuMeters {
    let snapshot: Snapshot
    let prefs: Preferences
    let icons: [Provider: NSImage]
    var dark: Bool
    var garden: MenuGarden? = nil
    private var monochrome: Bool { prefs.monochrome && prefs.style != .garden }
    var providers: [Provider] { prefs.visible(in: snapshot) }
    var flowerOnly: Bool { prefs.surface == .touch || providers.isEmpty }
    var labels: Bool { prefs.numbers || prefs.style == .numbers }
    private var markWidth: CGFloat { prefs.style == .garden ? 60 : (prefs.style == .bars ? 39 : (prefs.style == .numbers ? 15 : 19)) }
    private var gap: CGFloat { 6 }
    var stacked: Bool { labels && prefs.stacked }
    private var unitWidth: CGFloat { markWidth + (labels ? (stacked ? 46 : 34) : 0) }
    var width: CGFloat { flowerOnly ? 18 : CGFloat(providers.count) * (unitWidth + gap) - gap }
    var legend: String {
        let readings = providers.map { p in
            let meter = snapshot[p] ?? Meter()
            if stacked {
                let values = meter.rows(for: p).map { name, value in
                    name + " " + (value.map { $0.percent + " left" } ?? "unavailable")
                }
                return p.shortName + " " + values.joined(separator: ", ")
            }
            return p.shortName + " " + (meter.focused(prefs.focus).map { $0.percent + " left" } ?? "unavailable")
        }
        return (["Usage Bloom"] + readings).joined(separator: " · ")
    }

    static func loadIcons(_ directory: URL?) -> [Provider: NSImage] {
        var result = [Provider: NSImage]()
        guard let directory else { return result }
        for p in Provider.allCases { result[p] = NSImage(contentsOf: directory.appendingPathComponent(p.iconName + ".png")) }
        return result
    }

    func image() -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: 20), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            self.draw(in: c)
            return true
        }
        // The Garden redraws into the same status button without relayout.
        if prefs.style == .garden && !flowerOnly { image.cacheMode = .never }
        image.isTemplate = monochrome || flowerOnly
        return image
    }

    func draw(in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        let text: NSColor = monochrome ? .black : (dark ? .white : hex(0x161619))
        if flowerOnly {
            bloom(c, x: 9, fraction: 1, ink: .black)
            return
        }
        c.setLineCap(.round)
        for (i, p) in providers.enumerated() {
            let base = CGFloat(i) * (unitWidth + gap)
            let selected = snapshot[p]?.focused(prefs.focus)
            let fraction = CGFloat(selected?.current ?? 0) / 100
            let ink = monochrome ? text : p.ink(dark: dark)
            let center = CGPoint(x: base + 9.5, y: 10)
            let missing = selected == nil
            func icon(_ x: CGFloat, _ side: CGFloat) {
                let frame = CGRect(x: x - side / 2, y: 10 - side / 2, width: side, height: side)
                if !monochrome, let icon = icons[p] {
                    icon.draw(in: frame, from: .zero, operation: .sourceOver, fraction: missing ? 0.65 : 1)
                } else {
                    let letters = ["C", "X", "U", "G"]
                    string(letters[p.rawValue], center: x, size: side * 0.83, color: text)
                }
            }
            switch prefs.style {
            case .garden:
                c.saveGState()
                c.translateBy(x: base, y: 0)
                c.scaleBy(x: 2.0 / 3, y: 2.0 / 3)
                garden?.draw(p, in: c)
                c.restoreGState()
            case .rings:
                let radius: CGFloat = 8.25
                c.setLineWidth(2.1)
                c.setStrokeColor(ink.a(0.24))
                c.strokeEllipse(in: CGRect(x: center.x - radius, y: 10 - radius, width: 2 * radius, height: 2 * radius))
                if fraction > 0 {
                    c.setStrokeColor(ink.cgColor)
                    c.addArc(center: center, radius: radius, startAngle: .pi / 2,
                             endAngle: .pi / 2 - 2 * .pi * fraction, clockwise: true)
                    c.strokePath()
                }
                icon(center.x, 11.5)
            case .bloom:
                bloom(c, x: center.x, fraction: fraction, ink: ink)
                if missing { string("–", center: center.x, size: 9, color: text) }
            case .bars:
                icon(base + 7.5, 15)
                let x = base + 19
                c.setLineWidth(3.5)
                for level in [CGFloat(0), fraction] {
                    c.setStrokeColor(ink.a(level == 0 ? 0.24 : 1))
                    let length = level == 0 ? 17 : level * 17
                    c.move(to: CGPoint(x: x, y: 10))
                    c.addLine(to: CGPoint(x: x + length, y: 10))
                    c.strokePath()
                }
            case .numbers: icon(base + 7.5, 15)
            }
            if stacked {
                let rows = (snapshot[p] ?? Meter()).menuRows(for: p)
                for (index, row) in rows.enumerated() {
                    let y: CGFloat = rows.count == 1 ? 10 : (index == 0 ? 15 : 5)
                    drawRow(row, in: c, x: base + markWidth, y: y, ink: ink, text: text)
                }
            } else if labels {
                string(selected?.percent ?? "—", center: base + markWidth + 17, size: 11.5,
                       color: missing ? text.withAlphaComponent(0.6) : text)
            }
        }
    }

    // Use fixed columns and cap-height alignment so a reset from 0 to 100
    // never shifts a neighbouring provider or changes the panel's anchor.
    private func drawRow(_ row: (String, Window?), in c: CGContext, x: CGFloat, y: CGFloat,
                         ink: NSColor, text: NSColor) {
        func draw(_ value: String, right: CGFloat, size: CGFloat, color: NSColor) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
                .font: font, .foregroundColor: color
            ]))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            c.textMatrix = .identity
            c.textPosition = CGPoint(x: x + right - width, y: y - font.capHeight / 2)
            CTLineDraw(line, c)
        }
        draw(row.0, right: 18, size: 7, color: ink)
        if let window = row.1 {
            draw("\(Int(window.current.rounded()))", right: 38.5, size: 9, color: text)
            draw("%", right: 46, size: 7, color: text.withAlphaComponent(0.88))
        } else {
            draw("—", right: 39, size: 9, color: text.withAlphaComponent(0.58))
        }
    }

    private func string(_ value: String, center: CGFloat, size: CGFloat, color: NSColor) {
        let s = NSAttributedString(string: value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
        s.draw(at: NSPoint(x: center - s.size().width / 2, y: 10 - s.size().height / 2))
    }

    private func bloom(_ c: CGContext, x: CGFloat, fraction: CGFloat, ink: NSColor) {
        for petal in 0..<10 {
            c.saveGState()
            c.translateBy(x: x, y: 10)
            c.rotate(by: -CGFloat(petal) * .pi / 5)
            c.setFillColor(ink.a(0.18 + 0.82 * max(0, min(1, fraction * 10 - CGFloat(petal)))))
            c.fillEllipse(in: CGRect(x: -1.5, y: 2.25, width: 3, height: 6.6))
            c.restoreGState()
        }
        c.setFillColor(ink.cgColor)
        c.fillEllipse(in: CGRect(x: x - 1.65, y: 8.35, width: 3.3, height: 3.3))
    }
}

/// Reuse the section renderers and their drawing caches between animation frames.
final class MenuGarden {
    static let framesPerSecond = 30.0
    private var plants: [Provider: ArtRenderer] = [:]

    init(iconDir: URL?) {
        for p in Provider.allCases {
            let plant = ArtRenderer(width: 90, iconDir: iconDir)
            plant.showsLabels = false
            plants[p] = plant
        }
    }

    func apply(_ snapshot: Snapshot, prefs: Preferences) {
        for provider in prefs.visible(in: snapshot) {
            guard let plant = plants[provider] else { continue }
            var meter = snapshot[provider] ?? Meter()
            let focus = meter.focused(prefs.focus)
            if let selected = focus, meter.mo == nil {
                let second = prefs.focus == .secondary ||
                    (prefs.focus == .lowest && selected.current < (meter.h?.current ?? 101))
                if second { meter.wk = meter.h }
                meter.h = selected
            }
            plant.apply([provider: meter], providers: [provider])
            // Immediately match the numerical readout, including in reduced motion.
            plant.settle()
        }
    }

    func step(_ providers: [Provider], elapsed: TimeInterval) {
        // Never jump the garden forward by a whole sleep or a delayed event loop.
        let dt = CGFloat(min(0.1, max(0, elapsed)))
        for p in providers { plants[p]?.step(dt) }
    }
    func draw(_ p: Provider, in context: CGContext) { plants[p]?.draw(in: context) }
}
