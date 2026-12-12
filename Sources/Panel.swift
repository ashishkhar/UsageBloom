import Combine
import SwiftUI

/// UI state is owned by the main run loop. Previews and film exports use the same view with sample data.
final class PanelModel: ObservableObject {
    @Published var prefs: Preferences { didSet { if oldValue != prefs { changed(oldValue) } } }
    @Published var snapshot = Snapshot()
    @Published var refreshing = Set<Provider>()
    @Published var atLogin = false
    @Published var settings = false
    @Published var message: String?
    let supportsTouch: Bool
    let icons: [Provider: NSImage]
    var changed: (Preferences) -> Void = { _ in }
    var refresh: () -> Void = {}
    var login: () -> Void = {}
    var present: () -> Void = {}
    var quit: () -> Void = {}
    var launch: (Provider) -> Void = { _ in }

    init(prefs: Preferences, supportsTouch: Bool, icons: [Provider: NSImage]) {
        self.prefs = prefs
        self.supportsTouch = supportsTouch
        self.icons = icons
    }
}

struct BloomPanel: View {
    @ObservedObject var model: PanelModel
    @Environment(\.colorScheme) private var scheme
    private let accent = Color(nsColor: hex(0xE45A32))
    private var dark: Bool { scheme == .dark }
    private var muted: Color { Color.primary.opacity(0.64) }
    private var updating: Bool { !model.refreshing.intersection(model.prefs.enabled).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "camera.macro").font(.system(size: 21, weight: .medium)).foregroundStyle(accent)
                Text(model.settings ? "Customize" : "Usage Bloom").font(.system(size: 17, weight: .semibold))
                Spacer()
                if !model.settings {
                    Button(action: model.refresh) {
                        Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                    }.keyboardShortcut("r").help("Refresh now").accessibilityLabel("Refresh now")
                }
                Button { model.message = nil; model.settings.toggle() } label: {
                    if model.settings { Text("Done").fontWeight(.medium) }
                    else { Image(systemName: "slider.horizontal.3").frame(width: 22, height: 22) }
                }.help(model.settings ? "Back to usage" : "Customize providers and display")
                 .accessibilityLabel(model.settings ? "Done" : "Customize")
            }
            .buttonStyle(.plain).font(.system(size: 15)).padding(.bottom, 13)
            Divider()
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView(.vertical) { content.padding(.trailing, 8) }
            }
            if let message = model.message {
                Text(message).foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 9)
            }
            Divider()
            HStack {
                if model.settings {
                    Toggle("Open at login", isOn: Binding(get: { model.atLogin }, set: { _ in model.login() }))
                        .toggleStyle(.checkbox)
                } else {
                    Circle().fill(updating ? accent : (model.snapshot.isEmpty ? .secondary : Color.green))
                        .frame(width: 6, height: 6)
                    Text(updating ? "Refreshing…" : (model.snapshot.isEmpty ? "Waiting for data" : "Quota remaining"))
                        .foregroundStyle(muted)
                }
                Spacer()
                if model.prefs.surface.usesTouch {
                    Button("Show Touch Bar", action: model.present).buttonStyle(.plain)
                }
                Button("Quit", action: model.quit).buttonStyle(.plain).keyboardShortcut("q")
                    .padding(.leading, 8)
            }.font(.system(size: 12)).padding(.top, 12)
        }
        .padding(16).frame(width: 344)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private var content: some View {
        if model.settings { options } else { overview }
    }

    private var overview: some View {
        VStack(spacing: 0) {
            ForEach(Provider.allCases.filter(model.prefs.enabled.contains), id: \.self) { p in
                providerRow(p)
                Divider()
            }
            HStack {
                Text("Show in").foregroundStyle(muted)
                Spacer()
                Picker("Show in", selection: $model.prefs.surface) {
                    ForEach(Surface.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s).disabled(s.usesTouch && !model.supportsTouch)
                    }
                }.labelsHidden().fixedSize().disabled(!model.supportsTouch)
            }.padding(.top, 12)
            if model.prefs.surface != .touch {
                Picker("Menu bar style", selection: $model.prefs.style) {
                    ForEach(MeterStyle.allCases, id: \.self) { style in Text(style.rawValue).tag(style) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).padding(.top, 9)
            }
            Button { model.settings = true } label: {
                HStack {
                    Text("Customize").fontWeight(.medium)
                    Spacer()
                    Text(model.prefs.surface == .touch ? "Providers & animation" :
                         (model.prefs.stacked && (model.prefs.numbers || model.prefs.style == .numbers) ? "Both windows" : model.prefs.focus.rawValue))
                        .foregroundStyle(muted)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.vertical, 13)
        }
    }

    @ViewBuilder
    private func logo(_ p: Provider) -> some View {
        if let image = model.icons[p] {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 20, height: 20)
        }
    }

    private func providerRow(_ p: Provider) -> some View {
        let m = model.snapshot[p]
        let tint = Color(nsColor: p.ink(dark: dark))
        return VStack(spacing: 5) {
            HStack(spacing: 7) {
                Button { model.launch(p) } label: {
                    HStack(spacing: 6) {
                        logo(p)
                        Text(p.shortName).font(.system(size: 14, weight: .semibold))
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .medium))
                            .foregroundStyle(muted)
                    }
                }.buttonStyle(.plain).help("Open \(p.appName)")
                Spacer()
                Text(source(m, for: p)).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1)
            }
            if let m, m.hasData {
                ForEach(Array(m.rows(for: p).enumerated()), id: \.offset) { _, row in
                    let (title, window) = row
                    HStack(spacing: 9) {
                        Text(title).frame(width: 52, alignment: .leading).foregroundStyle(muted)
                        GeometryReader { proxy in
                            let width = proxy.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.09))
                                if let w = window {
                                    Capsule().fill(tint).frame(width: width * CGFloat(w.current / 100))
                                    if let pace = w.pace {
                                        Rectangle().fill(Color.primary.opacity(0.74)).frame(width: 1, height: 9)
                                            .offset(x: max(0, (width - 1) * CGFloat(pace)))
                                    }
                                }
                            }.frame(height: 5)
                        }.frame(height: 5)
                        Text(window?.percent ?? "—").fontWeight(.semibold).frame(width: 39, alignment: .trailing)
                        Text(window?.remainingTime ?? "—").foregroundStyle(muted).frame(width: 62, alignment: .trailing)
                    }
                    .font(.system(size: 11.5)).monospacedDigit()
                    .help(detail(window))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(title), \(detail(window))")
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func detail(_ w: Window?) -> String {
        guard let w else { return "No reading" }
        var parts = ["\(w.percent) left"]
        if let pace = w.pace { parts.append("Even pace \(Int((pace * 100).rounded()))%") }
        if let date = w.reset { parts.append("Reset \(date.formatted(date: .abbreviated, time: .shortened))") }
        return parts.joined(separator: " · ")
    }

    private func source(_ meter: Meter?, for p: Provider) -> String {
        if let meter { return meter.source }
        if model.refreshing.contains(p) { return "Checking…" }
        return ["Check Claude Code login", "Check Codex login", "Check Cursor login", "Check Antigravity CLI"][p.rawValue]
    }

    private func option(_ name: String, _ on: Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name, isOn: on).labelsHidden()
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Providers").font(.headline)
            ForEach(Provider.allCases, id: \.self) { p in
                HStack {
                    logo(p)
                    Text(p.title)
                    Spacer()
                    Toggle(p.title, isOn: Binding(get: { model.prefs.enabled.contains(p) }, set: { on in
                        if on { model.prefs.enabled.insert(p) }
                        else if model.prefs.enabled.count > 1 { model.prefs.enabled.remove(p) }
                    })).labelsHidden().disabled(model.prefs.enabled == [p])
                }
            }
            Text("Disabled providers stop refreshing. Keep at least one on.").font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Menu bar").font(.headline)
            Picker("Meter window", selection: $model.prefs.focus) {
                ForEach(FocusWindow.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
            }
            Text("H is your session and WK is your week. Cursor shows its own models above other models.").font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            option("Show percentages", $model.prefs.numbers).disabled(model.prefs.style == .numbers)
            option("Stack both windows", $model.prefs.stacked)
                .disabled(!model.prefs.numbers && model.prefs.style != .numbers)
            if model.prefs.style == .garden {
                option("Animate garden", $model.prefs.animateGarden)
            } else { option("Monochrome", $model.prefs.monochrome) }
            option("Hide missing readings on both bars", $model.prefs.hideMissing)
            if model.supportsTouch {
                Divider()
                Picker("Touch Bar animation", selection: $model.prefs.fps) {
                    ForEach([8, 15, 24, 30], id: \.self) { rate in Text("\(rate) fps").tag(rate) }
                }
            }
        }.toggleStyle(.switch).controlSize(.small).padding(.vertical, 14)
    }
}

/// Keep the upper edge fixed while changing panes, providers or meter width.
/// Coordinates are in screen space, including displays left of the main one.
struct PanelPlacement {
    static let width: CGFloat = 344
    let bounds: CGRect
    let centerX: CGFloat

    init(screen: CGRect, visible: CGRect, menuHeight: CGFloat, anchor: CGRect) {
        var area = visible.insetBy(dx: 6, dy: 6)
        let top = min(screen.maxY - menuHeight, anchor.minY)
        area.size.height = max(1, min(area.maxY, top - 6) - area.minY)
        bounds = area
        centerX = anchor.midX
    }

    func frame(height: CGFloat) -> CGRect {
        let w = min(Self.width, bounds.width)
        let h = min(ceil(height), bounds.height)
        let x = min(max((centerX - w / 2).rounded(), bounds.minX), bounds.maxX - w)
        return CGRect(x: x, y: bounds.maxY - h, width: w, height: h)
    }
}

/// Independent of the variable-length status item. A resizing NSPopover can
/// shift up into the menu bar when the hosting view changes its ideal height.
final class UsagePanel: NSPanel {
    private let host: NSHostingController<BloomPanel>
    private var placement: PanelPlacement?
    private var observation: AnyCancellable?
    private var outsideClick: Any?
    private var needsFit = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(model: PanelModel) {
        host = NSHostingController(rootView: BloomPanel(model: model))
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelPlacement.width, height: 1),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isMovable = false
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        title = "Usage Bloom"
        host.sizingOptions = []
        contentViewController = host
        host.view.wantsLayer = true
        if let layer = host.view.layer {
            layer.cornerRadius = 14
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            layer.borderColor = NSColor.gray.withAlphaComponent(0.35).cgColor
            layer.borderWidth = 0.75
        }
        observation = model.objectWillChange.sink { [weak self] _ in
            // Coalesce changes and measure after SwiftUI receives the new state.
            guard let self, self.isVisible, !self.needsFit else { return }
            self.needsFit = true
            DispatchQueue.main.async {
                self.needsFit = false
                self.fitContent()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(dismiss),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(dismiss),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func show(below button: NSStatusBarButton) {
        let item = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) ?? .zero
        let mouse = NSEvent.mouseLocation
        // With separate Spaces the status item may have a proxy on another screen.
        let clicked = NSScreen.screens.first { $0.frame.contains(mouse) && mouse.y >= $0.frame.maxY - max(40, $0.safeAreaInsets.top) }
        guard let screen = clicked ?? button.window?.screen ?? NSScreen.main else { return }
        let menu = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        let anchor: CGRect
        if screen.frame.intersects(item) && item.minY >= screen.frame.maxY - menu - 8 {
            anchor = item
        } else {
            anchor = CGRect(x: clicked == nil ? screen.visibleFrame.midX : mouse.x,
                            y: screen.frame.maxY - menu, width: 0, height: menu)
        }
        placement = PanelPlacement(screen: screen.frame, visible: screen.visibleFrame, menuHeight: menu, anchor: anchor)
        fitContent()
        makeKeyAndOrderFront(nil)
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                self?.dismiss()
            }
        }
    }

    private func fitContent() {
        guard let placement else { return }
        host.view.layoutSubtreeIfNeeded()
        let proposal = CGSize(width: PanelPlacement.width, height: placement.bounds.height)
        let size = host.sizeThatFits(in: proposal)
        let next = placement.frame(height: size.height)
        guard frame != next else { return }
        setFrame(next, display: true, animate: false)
        host.view.layoutSubtreeIfNeeded()
        // AppKit-backed toggles and pickers can acquire their final intrinsic
        // sizes only once the new pane is attached at the target width.
        let settled = placement.frame(height: host.sizeThatFits(in: proposal).height)
        if frame != settled { setFrame(settled, display: true, animate: false) }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    @objc func dismiss() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        placement = nil
        orderOut(nil)
    }
}
