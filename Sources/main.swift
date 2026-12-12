import AppKit
import ApplicationServices

import SwiftUI
import IOKit

// The optional Touch Bar integration is isolated from the menu bar and all polling.
private let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)
private func hasTouchBar() -> Bool {
    guard let dfr, dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") != nil,
          class_getClassMethod(NSTouchBar.self, NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")) != nil,
          class_getClassMethod(NSTouchBar.self, NSSelectorFromString("dismissSystemModalTouchBar:")) != nil else { return false }
    let match = IOServiceMatching("IOHIDDevice") as NSMutableDictionary
    match[kIOPropertyMatchKey] = ["Product": "TouchBarUserDevice"]
    let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
    if service != 0 { IOObjectRelease(service); return true }
    // Earlier machines may register the input device under a different name.
    guard let status = dlsym(dfr, "DFRGetStatus") else { return false }
    return unsafeBitCast(status, to: (@convention(c) () -> UInt32).self)() & 1 != 0
}

private func registerTray(_ item: NSCustomTouchBarItem, active: Bool) {
    guard let dfr, let fn = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
    let selector = NSSelectorFromString(active ? "addSystemTrayItem:" : "removeSystemTrayItem:")
    let cls: AnyObject = NSTouchBarItem.self
    if active, cls.responds(to: selector) { _ = cls.perform(selector, with: item) }
    typealias Fn = @convention(c) (UnsafeRawPointer, Bool) -> Void
    let identifier = trayID as NSString
    withExtendedLifetime(identifier) {
        unsafeBitCast(fn, to: Fn.self)(Unmanaged.passUnretained(identifier).toOpaque(), active)
    }
    if !active, cls.responds(to: selector) { _ = cls.perform(selector, with: item) }
}

// MARK: - constants

let bundleID = "dev.usagebloom.touchbar"
let artID = NSTouchBarItem.Identifier("\(bundleID).art")
let escID = NSTouchBarItem.Identifier("\(bundleID).esc")
let trayID = "\(bundleID).tray"
let supportDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Usage Bloom")

private let logQueue = DispatchQueue(label: "log")

func log(_ msg: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    logQueue.async {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let url = supportDir.appendingPathComponent("usage-bloom.log")
        // keep the log small
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let fh = try? FileHandle(forWritingTo: url) { fh.seekToEndOfFile(); fh.write(Data(line.utf8)); try? fh.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}

var iconDir: URL? {
    if let r = Bundle.main.resourceURL?.appendingPathComponent("icons"), FileManager.default.fileExists(atPath: r.path) { return r }
    let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/icons")
    return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
}

var artWidth: CGFloat {
    let v = UserDefaults.standard.double(forKey: "artWidth")
    return v > 0 ? CGFloat(min(550, max(440, v))) : 550  // widest that fits beside esc + Apple's Control Strip on a 13" bar
}

// MARK: - Touch Bar view

final class BloomView: NSView {
    let renderer: ArtRenderer
    var onTap: ((Provider) -> Void)?

    private var bitmap: CGContext?

    init(renderer: ArtRenderer) {
        self.renderer = renderer
        super.init(frame: NSRect(x: 0, y: 0, width: renderer.width, height: renderer.height))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: renderer.width).isActive = true
        heightAnchor.constraint(equalToConstant: renderer.height).isActive = true
        allowedTouchTypes = [.direct]
        wantsLayer = true
        layerContentsRedrawPolicy = .never   // we hand Core Animation finished frames ourselves
        layer?.contentsGravity = .resize
        layer?.isOpaque = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: renderer.width, height: renderer.height) }
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { render() }

    /// Draws one frame into a reused BGRA bitmap and sets it as the layer's contents.
    /// Much cheaper than AppKit's drawRect → backing-store path at animation rates.
    func render() {
        guard bounds.width > 1, bounds.height > 1, let layer else { return }
        let scale = window?.backingScaleFactor ?? 2
        let pw = Int((bounds.width * scale).rounded()), ph = Int((bounds.height * scale).rounded())
        if bitmap == nil || bitmap!.width != pw || bitmap!.height != ph {
            bitmap = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            bitmap?.scaleBy(x: scale, y: scale)
        }
        guard let ctx = bitmap else { return }
        renderer.width = bounds.width
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        renderer.draw(in: ctx)
        NSGraphicsContext.restoreGraphicsState()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = scale
        layer.contents = ctx.makeImage()
        CATransaction.commit()
    }

    override func touchesBegan(with event: NSEvent) {
        for touch in event.touches(matching: .began, in: self) {
            let p = touch.location(in: self)
            if let provider = renderer.tap(at: p.x, y: p.y) { onTap?(provider) }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let provider = renderer.tap(at: p.x, y: p.y) { onTap?(provider) }
    }
}

// MARK: - app

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    private let store = UsageStore()
    private lazy var renderer = ArtRenderer(width: artWidth, iconDir: iconDir)
    private lazy var view = BloomView(renderer: renderer)
    private var bar: NSTouchBar?
    private var tray: NSCustomTouchBarItem?
    private var status: NSStatusItem!
    private lazy var panel = UsagePanel(model: model)
    private var appearance: NSKeyValueObservation?
    private lazy var model: PanelModel = {
        let supported = hasTouchBar()
        return PanelModel(prefs: Preferences(defaults: .standard, supportsTouch: supported),
                          supportsTouch: supported, icons: MenuMeters.loadIcons(iconDir))
    }()
    private var asleep = false
    private var frameTimer: Timer?
    private lazy var garden = MenuGarden(iconDir: iconDir)
    private var gardenTimer: Timer?
    private var idleTimer: Timer?
    private var lastIdleCheck = 0.0
    static let idleCutoff: Double = 70
    var userIdleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
    private var last = CACurrentMediaTime()
    private let work = DispatchQueue(label: "usage", qos: .utility, attributes: .concurrent)
    private var pollTimers: [Provider: Timer] = [:]

    func applicationDidFinishLaunching(_ note: Notification) {
        let me = ProcessInfo.processInfo.processIdentifier
        if let previous = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { $0.processIdentifier != me }) {
            previous.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        model.changed = { [weak self] oldValue in self?.preferencesChanged(from: oldValue) }
        model.refresh = { [weak self] in self?.refreshAll(retryKeychain: true) }
        model.login = { [weak self] in self?.toggleLogin() }
        model.present = { [weak self] in self?.present() }
        model.quit = { NSApp.terminate(nil) }
        model.launch = { [weak self] p in self?.launch(p) }
        installLaunchAgentIfNeeded()
        model.atLogin = FileManager.default.fileExists(atPath: agentURL.path)
        // Save once, including the migrated display for v1 users.
        model.prefs.save(to: .standard)
        setupStatusItem()
        updateReadings()
        configureTouchBar()
        model.prefs.enabled.forEach(schedule)
        let clock = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, !self.asleep else { return }
            self.updateReadings()
        }
        clock.tolerance = 3
        RunLoop.main.add(clock, forMode: .common)

        // Pause drawing while the displays sleep; re-present and refresh after wake/unlock.
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(restartAnimation), name: .NSProcessInfoPowerStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(updateReadings), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        nc.addObserver(self, selector: #selector(waking), name: NSWorkspace.screensDidWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(waking), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        log("launched, art width \(artWidth)")
    }

    private func launch(_ p: Provider) {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: p.bundleID) else {
            model.message = "\(p.appName) could not be found in Applications."
            return
        }
        panel.dismiss()
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func preferencesChanged(from old: Preferences) {
        let prefs = model.prefs
        prefs.save(to: .standard)
        for p in old.enabled.subtracting(prefs.enabled) {
            pollTimers.removeValue(forKey: p)?.invalidate()
        }
        for p in prefs.enabled.subtracting(old.enabled) { schedule(p) }
        updateReadings()
        if old.surface != prefs.surface { configureTouchBar() }
        else if old.fps != prefs.fps { restartAnimation() }
    }

    private func configureTouchBar() {
        guard model.supportsTouch else { return }
        if !model.prefs.surface.usesTouch { removeTouchBar(); return }
        if bar == nil {
            view.onTap = { [weak self] p in self?.launch(p) }
            let newBar = NSTouchBar()
            newBar.delegate = self
            newBar.defaultItemIdentifiers = [escID, artID]
            bar = newBar
            let item = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(trayID))
            let button = NSButton(image: trayImage(), target: self, action: #selector(present))
            button.isBordered = false
            item.view = button
            tray = item
            registerTray(item, active: true)
        }
        updateReadings()
        present()
        startAnimating()
    }

    private func removeTouchBar() {
        stopAnimating()
        if let bar {
            let cls: AnyObject = NSTouchBar.self
            _ = cls.perform(NSSelectorFromString("dismissSystemModalTouchBar:"), with: bar)
        }
        if let tray { registerTray(tray, active: false) }
        bar = nil
        tray = nil
    }

    func applicationWillTerminate(_ notification: Notification) { removeTouchBar() }

    private var fps: Double {
        let chosen = Double(model.prefs.fps)
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? min(chosen, 12) : chosen
    }

    func startAnimating() {
        guard !asleep, bar != nil, frameTimer == nil else { return }
        last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self] _ in self?.frame() }
        t.tolerance = 0.2 / fps
        RunLoop.main.add(t, forMode: .common)
        frameTimer = t
    }

    private func stopAnimating() {
        frameTimer?.invalidate()
        frameTimer = nil
        idleTimer?.invalidate()
        idleTimer = nil
    }

    @objc func sleeping() {
        asleep = true
        if panel.isVisible { panel.dismiss() }
        stopAnimating()
        gardenTimer?.invalidate()
        gardenTimer = nil
    }
    @objc func restartAnimation() { stopAnimating(); startAnimating(); updateReadings() }

    @objc func waking() {
        asleep = false
        startAnimating()
        present()
        updateReadings()
        refreshAll()
    }

    /// Stop rendering while the bar is dark; poll once a second to resume on activity.
    func goIdle() {
        frameTimer?.invalidate(); frameTimer = nil
        guard idleTimer == nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.userIdleSeconds < AppDelegate.idleCutoff else { return }
            self.idleTimer?.invalidate(); self.idleTimer = nil
            self.startAnimating()
        }
    }

    func frame() {
        let now = CACurrentMediaTime()
        if now - lastIdleCheck > 1 {
            lastIdleCheck = now
            if userIdleSeconds > AppDelegate.idleCutoff { goIdle(); return }
        }
        let dt = CGFloat(min(0.1, now - last)); last = now
        renderer.step(dt)
        view.render()
    }

    private func schedule(_ p: Provider) {
        refresh(p)
        let timer = Timer(timeInterval: p.intervals, repeats: true) { [weak self] _ in self?.refresh(p) }
        timer.tolerance = p.intervals * 0.1
        RunLoop.main.add(timer, forMode: .common)
        pollTimers[p] = timer
    }

    private func refresh(_ p: Provider) {
        guard !asleep, model.prefs.enabled.contains(p), model.refreshing.insert(p).inserted else { return }
        work.async { [weak self] in
            guard let self else { return }
            self.store.refresh(p)
            DispatchQueue.main.async {
                self.model.refreshing.remove(p)
                self.updateReadings()
            }
        }
    }

    @objc private func updateReadings() {
        model.snapshot = store.snapshot.filter { model.prefs.enabled.contains($0.key) }
        let prefs = model.prefs
        let usesGarden = prefs.style == .garden && prefs.surface != .touch
        if usesGarden { garden.apply(model.snapshot, prefs: prefs) }
        let animate = usesGarden && prefs.animateGarden && !asleep &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
        updateGardenAnimation(animate ? prefs.visible(in: model.snapshot) : [])
        updateStatus()
        if bar != nil {
            renderer.apply(model.snapshot, providers: model.prefs.visible(in: model.snapshot))
        }
    }

    private var movingPlants: [Provider] = []

    private func updateGardenAnimation(_ providers: [Provider]) {
        movingPlants = providers
        guard !providers.isEmpty else {
            gardenTimer?.invalidate()
            gardenTimer = nil
            return
        }
        guard gardenTimer == nil else { return }
        var lastFrame = CACurrentMediaTime()
        var checkIdleAt = lastFrame
        var idle = false
        let interval = 1 / MenuGarden.framesPerSecond
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self, let button = self.status.button else { return }
            let now = CACurrentMediaTime()
            let elapsed = now - lastFrame
            lastFrame = now
            if now >= checkIdleAt {
                checkIdleAt = now + 1
                idle = self.userIdleSeconds >= Self.idleCutoff
                if idle { timer.fireDate = Date(timeIntervalSinceNow: 1) }
            }
            guard !idle else { return }
            self.garden.step(self.movingPlants, elapsed: elapsed)
            // Keep the same NSImage, button geometry, tooltip and accessibility label.
            button.needsDisplay = true
        }
        timer.tolerance = 0.001
        RunLoop.main.add(timer, forMode: .common)
        gardenTimer = timer
    }

    private func refreshAll(retryKeychain: Bool = false) {
        if retryKeychain { store.cursorKeychainDenied = false }
        model.message = nil
        model.prefs.enabled.forEach(refresh)
    }

    @objc func present() {
        guard let bar, model.prefs.surface.usesTouch, !asleep else { return }
        let cls: AnyObject = NSTouchBar.self
        let selector = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        _ = cls.perform(selector, with: bar, with: trayID as NSString)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case artID:
            let item = NSCustomTouchBarItem(identifier: artID)
            item.view = view
            view.translatesAutoresizingMaskIntoConstraints = false
            return item
        case escID:
            let item = NSCustomTouchBarItem(identifier: escID)
            let b = NSButton(title: "esc", target: self, action: #selector(escape))
            b.font = NSFont.systemFont(ofSize: 13)
            b.widthAnchor.constraint(equalToConstant: 50).isActive = true
            item.view = b
            return item
        default: return nil
        }
    }

    @objc func escape() {
        guard AXIsProcessTrusted() else { promptAccessibility(); return }
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: src, virtualKey: 0x35, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: src, virtualKey: 0x35, keyDown: false)?.post(tap: .cghidEventTap)
    }

    func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: menu bar

    private func setupStatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = status.button else { return }
        button.target = self
        button.action = #selector(togglePanel)
        button.imageScaling = .scaleNone
        appearance = button.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }
        updateStatus()
    }

    private func updateStatus() {
        guard let button = status?.button else { return }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let meters = MenuMeters(snapshot: model.snapshot, prefs: model.prefs, icons: model.icons, dark: dark,
                                garden: model.prefs.style == .garden ? garden : nil)
        button.image = meters.image()
        if button.toolTip != meters.legend {
            button.toolTip = meters.legend
            button.setAccessibilityLabel(meters.legend)
        }
    }

    @objc private func togglePanel() {
        if panel.isVisible { panel.dismiss(); return }
        guard let button = status.button else { return }
        model.settings = false
        model.message = nil
        updateReadings()
        panel.show(below: button)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Finder can recover the controls if a wide item falls behind a display notch.
        if status?.button?.window?.isVisible != true {
            model.prefs.style = .rings
            model.prefs.numbers = false
        }
        if !panel.isVisible { DispatchQueue.main.async { self.togglePanel() } }
        return true
    }

    // MARK: login (LaunchAgent — survives ad-hoc signing, unlike SMAppService)

    var agentURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(bundleID).plist") }

    func installLaunchAgentIfNeeded() {
        // Only the real app bundle manages the login item (never a dev/test binary).
        guard Bundle.main.bundleIdentifier == bundleID else { return }
        if FileManager.default.fileExists(atPath: agentURL.path) { writeAgent() }
    }

    func writeAgent() {
        guard Bundle.main.bundleIdentifier == bundleID, let exe = Bundle.main.executablePath,
              !exe.hasPrefix("/Volumes/"), !exe.contains("/AppTranslocation/") else {
            model.message = "Move Usage Bloom to Applications to enable login."
            return
        }
        let plist: [String: Any] = [
            "Label": bundleID,
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
        ]
        try? FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !(plist as NSDictionary).write(to: agentURL, atomically: true) {
            model.message = "Could not update the login item."
        }
    }

    @objc func toggleLogin() {
        if FileManager.default.fileExists(atPath: agentURL.path) { try? FileManager.default.removeItem(at: agentURL) }
        else { writeAgent() }
        model.atLogin = FileManager.default.fileExists(atPath: agentURL.path)
    }

    func trayImage() -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let pals = Provider.allCases.map { $0.palette }
            for k in 0..<6 {
                ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: CGFloat(k) / 6 * 2 * .pi + 0.26)
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 1.5, y: 0))
                p.addQuadCurve(to: CGPoint(x: 8, y: 0), control: CGPoint(x: 5, y: 3))
                p.addQuadCurve(to: CGPoint(x: 1.5, y: 0), control: CGPoint(x: 5, y: -3))
                ctx.addPath(p); ctx.setFillColor(pals[k % 3].band.cgColor); ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.setFillColor(hex(0xF2B705).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4))
            return true
        }
    }
}

// MARK: - offscreen rendering (showcase video / icon)

func renderFrames(dir: String, seconds: Double, fps: Double, width: CGFloat, scale: CGFloat, demo: Bool) {
    let store = UsageStore()
    store.cursorKeychainDenied = !args.contains("--keychain") // no keychain prompts for renders
    let group = DispatchGroup()
    if !demo { for p in Provider.allCases { DispatchQueue.global().async(group: group) { store.refresh(p) } } }
    group.wait()
    let real = store.snapshot
    for (p, m) in real { FileHandle.standardError.write(Data("\(p): \(m.source)\n".utf8)) }
    let r = ArtRenderer(width: width, iconDir: iconDir)
    r.apply(real)
    if dir != "-" { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    let frames = Int(seconds * fps)
    let dt = CGFloat(1 / fps)
    func w(_ left: Double, _ pace: Double, _ dur: Double) -> Window { Window(left: left, reset: Date().addingTimeInterval(pace * dur), duration: dur) }
    func m(_ h: Double?, _ hp: Double, _ wk: Double?, _ wp: Double, mo: Double? = nil) -> Meter {
        var x = Meter()
        if let mo { x.mo = w(mo, wp, 30 * 86400); return x }
        x.h = h.map { w($0, hp, 18000) }; x.wk = wk.map { w($0, wp, 604800) }; return x
    }
    for i in 0..<frames {
        autoreleasepool {
        let t = Double(i) / fps
        if demo {
            // Keyframes that show every state: full bloom, wilt, recovery.
            var scripted: Snapshot = [.claude: m(78, 0.55, 46, 0.3), .codex: m(61, 0.4, 82, 0.76),
                .cursor: { var x = m(42, 0.32, 67, 0.32); x.tags = ("CUR", "OTH"); return x }(), .gemini: m(88, 0.7, 73, 0.6)]
            if t >= 4.5 && t < 8.5 {
                scripted = [.claude: m(100, 0.95, 100, 0.9), .cursor: { var x = m(72, 0.5, 40, 0.5); x.tags = ("CUR", "OTH"); return x }(), .gemini: m(55, 0.4, 85, 0.6)]
            } else if t >= 8.5 && t < 12.5 {
                scripted = [.claude: m(6, 0.5, 4, 0.3), .cursor: { var x = m(3, 0.2, 0, 0.2); x.tags = ("CUR", "OTH"); return x }(), .gemini: m(100, 1, 100, 1)]
            }
            r.apply(scripted)
        }
        r.step(dt)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(r.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: r.height)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        r.draw(in: g.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        if dir == "-" {
            // Raw RGBA frames on stdout, e.g. `| ffmpeg -f rawvideo -pix_fmt rgba -s WxH -i -` (no disk use).
            let rowBytes = rep.pixelsWide * 4
            var frame = Data(capacity: rowBytes * rep.pixelsHigh)
            for y in 0..<rep.pixelsHigh { frame.append(rep.bitmapData! + y * rep.bytesPerRow, count: rowBytes) }
            FileHandle.standardOutput.write(frame)
        } else {
            let png = rep.representation(using: .png, properties: [:])!
            try? png.write(to: URL(fileURLWithPath: String(format: "%@/f%05d.png", dir, i)))
        }
        }
    }
    if dir != "-" { print("rendered \(frames) frames to \(dir)") }
}

func renderIcon(path: String, size: Int) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    drawAppIcon(size: CGFloat(size), in: g.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// MARK: - entry

let args = CommandLine.arguments
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

if let dir = arg("--render") {
    renderFrames(dir: dir, seconds: Double(arg("--seconds") ?? "6") ?? 6, fps: Double(arg("--fps") ?? "60") ?? 60,
                 width: CGFloat(Double(arg("--width") ?? "") ?? Double(artWidth)), scale: CGFloat(Double(arg("--scale") ?? "2") ?? 2),
                 demo: args.contains("--demo"))
    exit(0)
}
if let n = arg("--bench").flatMap(Int.init) {
    let r = ArtRenderer(width: 550, iconDir: iconDir)
    var snap = Snapshot()
    func w(_ l: Double) -> Window { Window(left: l, reset: Date().addingTimeInterval(9000), duration: 18000) }
    for p in [Provider.claude, .cursor, .gemini] { snap[p] = Meter(h: w(60), wk: w(30)) }
    r.apply(snap)
    let cg = CGContext(data: nil, width: 1100, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    cg.scaleBy(x: 2, y: 2)
    let g = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.current = g
    let t0 = CACurrentMediaTime()
    for _ in 0..<n { r.step(1.0 / 30); r.draw(in: g.cgContext) }
    print(String(format: "%.2f ms/frame", (CACurrentMediaTime() - t0) * 1000 / Double(n)))
    exit(0)
}
if let path = arg("--icon") { renderIcon(path: path, size: Int(arg("--size") ?? "1024") ?? 1024); exit(0) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
