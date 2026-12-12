import AppKit

// Run with scripts/test.sh. These tests never read credentials or contact a provider.
func log(_ message: String) {}
let suite = "dev.usagebloom.tests." + UUID().uuidString
let d = UserDefaults(suiteName: suite)!
defer { d.removePersistentDomain(forName: suite) }
let initial = Preferences(defaults: d, supportsTouch: true)
precondition(initial.surface == .menu && initial.enabled.count == 4 && initial.stacked)
d.set(true, forKey: "didOfferLogin")
precondition(Preferences(defaults: d, supportsTouch: true).surface == .both)
precondition(Preferences(defaults: d, supportsTouch: false).surface == .menu)
var prefs = initial
prefs.surface = .both
prefs.style = .garden
prefs.focus = .lowest
prefs.numbers = false
prefs.stacked = false
prefs.animateGarden = false
prefs.monochrome = true
prefs.enabled = [.claude, .cursor]
prefs.hideMissing = true
prefs.fps = 15
prefs.save(to: d)
precondition(Preferences(defaults: d, supportsTouch: true) == prefs)
precondition(Preferences(defaults: d, supportsTouch: false).surface == .menu)
d.set(Provider.allCases.map(\.iconName), forKey: "excluded")
d.set(1000, forKey: "fps")
let recovered = Preferences(defaults: d, supportsTouch: true)
precondition(!recovered.enabled.isEmpty && recovered.fps == 24)

func fixture(_ n: Double, _ seconds: Double = 9000) -> Window {
    Window(left: n, reset: Date().addingTimeInterval(seconds), duration: 18000)
}
let expired = fixture(3, -60)
precondition(expired.current == 100 && expired.pace == nil)
let fresh = fixture(23)
precondition((0.49...0.51).contains(fresh.pace!) && fresh.percent == "23%")
precondition(fresh.remainingTime == "2h 30m" && fixture(43, 1).remainingTime == "1m")
precondition(fixture(0, 180000).remainingTime == "2d 2h")
precondition(parseISO("2026-02-11T01:00:00.321000+00:00") != nil)
precondition(parseISO("2026-02-11T01:00:00Z") != nil && parseISO("invalid") == nil)

let dual = Meter(h: fixture(75), wk: Window(left: 23, reset: fresh.reset, duration: 604800))
precondition(dual.focused(.primary)?.current == 75 && dual.focused(.secondary)?.current == 23)
precondition(dual.focused(.lowest)?.current == 23)
let single = Meter(wk: fresh)
let monthly = Meter(mo: fixture(0))
for focus in FocusWindow.allCases {
    precondition(single.focused(focus)?.current == 23)
    precondition(monthly.focused(focus)?.current == 0)
    precondition(Meter().focused(focus) == nil)
}
precondition(monthly.rows(for: .cursor).count == 1)
precondition(dual.rows(for: .cursor).map(\.0) == ["Cursor", "Other"])
precondition(prefs.visible(in: [.claude: dual, .codex: dual, .cursor: Meter()]) == [.claude])
precondition(dual.menuRows(for: .claude).map(\.0) == ["H", "WK"])
precondition(dual.menuRows(for: .cursor).map(\.0) == ["CUR", "OTH"])
precondition(single.menuRows(for: .codex)[0].1 == nil && single.menuRows(for: .codex)[1].1?.current == 23)
precondition(monthly.menuRows(for: .cursor).map(\.0) == ["MO"])
precondition(Meter().menuRows(for: .gemini).allSatisfy { $0.1 == nil })

// The panel must grow down and stay inside the work area on either display.
for screen in [CGRect(x: 0, y: 0, width: 1440, height: 900),
               CGRect(x: -1280, y: 220, width: 1280, height: 720),
               CGRect(x: 0, y: -480, width: 800, height: 480)] {
    let visible = CGRect(x: screen.minX + 40, y: screen.minY + 55,
                         width: screen.width - 40, height: screen.height - 85)
    for x in [screen.minX, screen.midX, screen.maxX - 18] {
        let anchor = CGRect(x: x, y: screen.maxY - 30, width: 18, height: 30)
        let placement = PanelPlacement(screen: screen, visible: visible, menuHeight: 30, anchor: anchor)
        for h in [240, 439, 518, 566, 740] {
            let frame = placement.frame(height: CGFloat(h))
            precondition(visible.contains(frame) && frame.maxY == anchor.minY - 6)
            precondition(frame.height == min(CGFloat(h), visible.height - 12))
        }
    }
}
let snap: Snapshot = [.claude: dual, .codex: single, .cursor: monthly, .gemini: Meter(h: expired, wk: fixture(5))]
let dir = URL(fileURLWithPath: "Resources/icons", isDirectory: true)
let icons = MenuMeters.loadIcons(dir)
precondition(icons.count == 4)
let garden = MenuGarden(iconDir: dir)
let cg = CGContext(data: nil, width: 1120, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
cg.scaleBy(x: 2, y: 2)
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
for surface in Surface.allCases {
    for style in MeterStyle.allCases {
        for focus in FocusWindow.allCases {
            for (labels, stacked) in [(false, false), (false, true), (true, false), (true, true)] {
                var selected = Preferences()
                selected.surface = surface
                selected.style = style
                selected.focus = focus
                selected.numbers = labels
                selected.stacked = stacked
                garden.apply(snap, prefs: selected)
                garden.step(Provider.allCases, elapsed: 1 / MenuGarden.framesPerSecond)
                let strip = MenuMeters(snapshot: snap, prefs: selected, icons: icons, dark: labels, garden: garden)
                precondition(strip.width == strip.image().size.width)
                precondition(strip.flowerOnly == (surface == .touch))
                precondition((18...442).contains(strip.width))
                if strip.stacked {
                    precondition(strip.legend.contains("Claude 5 hours 75% left, Weekly 23% left"))
                    precondition(strip.legend.contains("Cursor Monthly 0% left"))
                } else { precondition(strip.legend.contains("Cursor 0%")) }
                if style == .garden && !strip.flowerOnly {
                    precondition(strip.image().cacheMode == .never)
                    precondition(strip.width == (labels ? (stacked ? 442 : 394) : 258))
                }
                strip.draw(in: cg)
            }
        }
    }
}
let hidden = MenuMeters(snapshot: [:], prefs: prefs, icons: icons, dark: false)
precondition(hidden.flowerOnly && hidden.width == 18)
let art = ArtRenderer(width: 550, iconDir: dir)
art.apply(snap, providers: [.codex, .cursor])
art.settle()
precondition(art.tap(at: 2, y: 5) == .codex && art.tap(at: 549, y: 5) == .cursor)
art.draw(in: cg)
art.apply([:], providers: [])
art.draw(in: cg)
precondition(art.tap(at: 2, y: 5) == nil)
print("Passed preference migration, window math, panel placement, 180 menu configurations and Touch Bar hit testing.")
