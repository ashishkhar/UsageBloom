import AppKit
import SwiftUI

// Offline artwork for the films, README and web demo. Never instantiates UsageStore.
func log(_ message: String) {}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
guard FileManager.default.fileExists(atPath: root.appendingPathComponent("Resources/icons").path) else {
    FileHandle.standardError.write(Data("Run scripts/previews.sh in the project.\n".utf8))
    exit(2)
}
let icons = MenuMeters.loadIcons(root.appendingPathComponent("Resources/icons"))
let samples: [(Double, Double, Double, Double, String)] = [
    (78, 46, 2.55, 74, "Claude Code login"), (61, 82, 1.7, 117, "Codex login"),
    (42, 67, 252, 252, "Cursor login"), (88, 73, 3.6, 93, "Antigravity login")
]
func sample() -> Snapshot {
    var data = Snapshot()
    for p in Provider.allCases {
        let (h, wk, hTime, wTime, source) = samples[p.rawValue]
        data[p] = Meter(h: Window(left: h, reset: Date().addingTimeInterval(hTime * 3600), duration: p == .cursor ? 2592000 : 18000),
                        wk: Window(left: wk, reset: Date().addingTimeInterval(wTime * 3600), duration: p == .cursor ? 2592000 : 604800),
                        source: source, tags: p == .cursor ? ("CUR","OTH") : ("H","WK"))
    }
    return data
}

func write(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(path))
}

func render(size: NSSize, scale: CGFloat, draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    draw(g.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func capturePanel(_ isSettings: Bool, _ dark: Bool, _ file: String) {
    let model = PanelModel(prefs: Preferences(), supportsTouch: true, icons: icons)
    model.snapshot = sample()
    model.settings = isSettings
    let host = NSHostingView(rootView: BloomPanel(model: model))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 344, height: 600),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    window.setContentSize(host.fittingSize)
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    write(rep, file)
}

if CommandLine.arguments.contains("--garden-loop") {
    let garden = MenuGarden(iconDir: root.appendingPathComponent("Resources/icons"))
    var prefs = Preferences()
    prefs.style = .garden
    let snap = sample()
    garden.apply(snap, prefs: prefs)
    let r = MenuMeters(snapshot: snap, prefs: prefs, icons: icons, dark: true, garden: garden)
    precondition(r.width == 442, "Update the ffmpeg dimensions in film/make.sh")
    // Use tightly packed rows to accommodate AppKit's bitmap stride on both architectures.
    for _ in 0..<Int(12 * MenuGarden.framesPerSecond) {
        autoreleasepool {
            garden.step(Provider.allCases, elapsed: 1 / MenuGarden.framesPerSecond)
            let rep = render(size: NSSize(width: r.width, height: 20), scale: 3) { r.draw(in: $0) }
            var frame = Data()
            for y in 0..<rep.pixelsHigh { frame.append(rep.bitmapData! + y * rep.bytesPerRow, count: rep.pixelsWide * 4) }
            FileHandle.standardOutput.write(frame)
        }
    }
    exit(0)
}

capturePanel(false, true, "media/panel.png")
capturePanel(false, false, "film/build/panel-light.png")
capturePanel(true, true, "film/build/settings.png")
let garden = MenuGarden(iconDir: root.appendingPathComponent("Resources/icons"))
var prefs = Preferences()
for style in MeterStyle.allCases {
    prefs.style = style
    for focus in [FocusWindow.primary, .secondary] {
        prefs.focus = focus
        for (numbers, stacked) in [(true, true), (true, false), (false, false)] where numbers || style != .numbers {
            prefs.numbers = numbers
            prefs.stacked = stacked
            garden.apply(sample(), prefs: prefs)
            let r = MenuMeters(snapshot: sample(), prefs: prefs, icons: icons, dark: true, garden: garden)
            let preview = render(size: NSSize(width: r.width, height: 20), scale: 6) { r.draw(in: $0) }
            let suffix = (stacked ? "-stacked" : (numbers ? "" : "-compact")) + (focus == .primary ? "" : "-secondary")
            write(preview, "site/media/\(style.rawValue.lowercased())\(suffix).png")
            if style == .rings && stacked && focus == .primary {
                write(render(size: NSSize(width: r.width + 30, height: 32), scale: 4) { c in
                    c.setFillColor(hex(0x181819).cgColor)
                    c.fill(CGRect(x: 0, y: 0, width: r.width + 30, height: 32))
                    c.translateBy(x: 15, y: 6)
                    r.draw(in: c)
                }, "media/menu-bar.png")
            }
        }
    }
}
let touch = ArtRenderer(width: 550, iconDir: root.appendingPathComponent("Resources/icons"))
touch.apply(sample())
for _ in 0..<140 { touch.step(1.0/30) }
write(render(size: NSSize(width: 550, height: 30), scale: 4) { touch.draw(in: $0) }, "media/touch-bar.png")
