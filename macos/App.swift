import AppKit
import Combine
import SwiftUI

final class SwipeHostingView: NSHostingView<ClockView> {
    var model: Carousel!
    var store: CityStore!
    var contextMenuBuilder: (() -> NSMenu)?
    private var accum: CGFloat = 0
    private var fired = false

    override func scrollWheel(with e: NSEvent) {
        let count = store.settings.cities.count
        if !e.momentumPhase.isEmpty { return }
        if e.phase.isEmpty {
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            if d != 0 {
                model.shift(d > 0 ? -1 : 1, count: count) { next in
                    self.store.settings.offset = next
                    self.store.save()
                }
            }
            return
        }
        if e.phase.contains(.began) { accum = 0; fired = false }
        accum += e.scrollingDeltaX
        if !fired && abs(accum) > 25 {
            model.shift(accum > 0 ? -1 : 1, count: count) { next in
                self.store.settings.offset = next
                self.store.save()
            }
            fired = true
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { accum = 0; fired = false }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuBuilder?()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var settingsWindow: NSWindow?
    var statusItem: NSStatusItem?
    let store = CityStore()
    lazy var model = Carousel(offset: store.settings.offset)
    let weather = Weather()
    private var cancellables = Set<AnyCancellable>()
    private var hostView: SwipeHostingView?

    func defaultOrigin(for size: NSSize) -> NSPoint {
        let primary = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = max(primary.minX + 24, min(primary.minX + 376, primary.maxX - size.width - 24))
        let y = max(primary.minY + 24, primary.maxY - 229 - size.height)
        return NSPoint(x: x, y: y)
    }

    func clampedOrigin(_ candidate: NSPoint, size: NSSize) -> NSPoint {
        let targetScreen = NSScreen.screens.first(where: { $0.frame.intersects(NSRect(origin: candidate, size: size)) })
            ?? NSScreen.screens.first
        guard let frame = targetScreen?.visibleFrame else { return candidate }
        let x = min(max(candidate.x, frame.minX), max(frame.minX, frame.maxX - size.width))
        let y = min(max(candidate.y, frame.minY), max(frame.minY, frame.maxY - size.height))
        return NSPoint(x: x, y: y)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        let initialSize = Grid.cardSize(visibleCount: model.shown(from: store.settings.cities).count)
        let nsSize = NSSize(width: initialSize.width, height: initialSize.height)

        var origin = defaultOrigin(for: nsSize)
        if let x = store.settings.originX, let y = store.settings.originY {
            let saved = NSPoint(x: x, y: y)
            if NSScreen.screens.contains(where: { $0.frame.intersects(NSRect(origin: saved, size: nsSize)) }) {
                origin = clampedOrigin(saved, size: nsSize)
            }
        }

        window = NSWindow(contentRect: NSRect(origin: origin, size: nsSize),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        applyWindowLevel()
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "WorldClock"

        let root = ClockView(store: store, model: model, weather: weather, onOpenSettings: { [weak self] in
            self?.openSettings()
        })
        let host = SwipeHostingView(rootView: root)
        host.model = model
        host.store = store
        host.contextMenuBuilder = { [weak self] in self?.buildMenu() ?? NSMenu() }
        host.frame = NSRect(origin: .zero, size: nsSize)
        window.contentView = host
        self.hostView = host
        window.orderFrontRegardless()

        setupStatusItem()
        weather.start(cities: store.settings.cities)

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                self.weather.refresh(cities: self.store.settings.cities)
            }
        }

        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
            guard let self else { return }
            let o = self.window.frame.origin
            self.store.settings.originX = Double(o.x)
            self.store.settings.originY = Double(o.y)
            self.store.save()
        }

        store.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] next in
                guard let self else { return }
                self.model.clamp(count: next.cities.count)
                self.applyWindowLevel()
                let shownCount = self.model.shown(from: next.cities).count
                let targetSize = Grid.cardSize(visibleCount: shownCount)
                let nsTarget = NSSize(width: targetSize.width, height: targetSize.height)
                if self.window.frame.size != nsTarget {
                    let oldTop = self.window.frame.maxY
                    let newOrigin = self.clampedOrigin(NSPoint(x: self.window.frame.minX, y: oldTop - nsTarget.height), size: nsTarget)
                    self.window.setFrame(NSRect(origin: newOrigin, size: nsTarget), display: true)
                    self.hostView?.frame = NSRect(origin: .zero, size: nsTarget)
                }
                self.statusItem?.menu = self.buildMenu()
            }
            .store(in: &cancellables)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit WorldClock", action: #selector(menuQuit), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func applyWindowLevel() {
        if store.settings.pinToDesktop {
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
        } else {
            window.level = .floating
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "globe", accessibilityDescription: "WorldClock")
            btn.toolTip = "WorldClock"
        }
        item.menu = buildMenu()
        statusItem = item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let manage = NSMenuItem(title: "Manage Cities & Settings...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        manage.target = self
        menu.addItem(manage)

        let refresh = NSMenuItem(title: "Refresh Weather", action: #selector(menuRefreshWeather), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        menu.addItem(.separator())

        let pin = NSMenuItem(title: "Pin to Desktop", action: #selector(menuTogglePin), keyEquivalent: "")
        pin.target = self
        pin.state = store.settings.pinToDesktop ? .on : .off
        menu.addItem(pin)

        let fmt = NSMenuItem(title: "12-Hour Clock", action: #selector(menuToggle12Hour), keyEquivalent: "")
        fmt.target = self
        fmt.state = store.settings.use12Hour ? .on : .off
        menu.addItem(fmt)

        let reset = NSMenuItem(title: "Reset Position", action: #selector(menuResetPosition), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit WorldClock", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func menuOpenSettings() { openSettings() }

    @objc private func menuRefreshWeather() {
        weather.refresh(cities: store.settings.cities)
    }

    @objc private func menuTogglePin() {
        store.settings.pinToDesktop.toggle()
        store.save()
        statusItem?.menu = buildMenu()
    }

    @objc private func menuToggle12Hour() {
        store.settings.use12Hour.toggle()
        store.save()
        statusItem?.menu = buildMenu()
    }

    @objc private func menuResetPosition() {
        resetWidgetPosition()
    }

    @objc private func menuQuit() {
        store.saveSync()
        NSApp.terminate(nil)
    }

    func resetWidgetPosition() {
        let size = window.frame.size
        let origin = defaultOrigin(for: size)
        window.setFrameOrigin(origin)
        window.orderFrontRegardless()
        store.settings.originX = Double(origin.x)
        store.settings.originY = Double(origin.y)
        store.save()
    }

    func openSettings() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(
            store: store,
            weather: weather,
            onResetPosition: { [weak self] in self?.resetWidgetPosition() },
            onClose: { [weak self] in self?.settingsWindow?.close() }
        )
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "WorldClock — Cities & Settings"
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: view)
        settingsWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow {
            statusItem?.menu = buildMenu()
        }
    }
}

// MARK: - Offscreen Snapshot (--render out.png dark|light ISO8601 [offset])

@MainActor
func renderSnapshot(_ args: [String]) {
    let out = args[2]
    let scheme: ColorScheme = args[3] == "light" ? .light : .dark
    let iso = ISO8601DateFormatter()
    let date = iso.date(from: args[4]) ?? Date()
    let offset = args.count > 5 ? Int(args[5]) ?? 0 : 0
    let env = ProcessInfo.processInfo.environment

    let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("wc-snap-\(UUID().uuidString).json")
    let store = CityStore(fileURL: tmpURL, migrateDefaults: false)
    if env["STRESS"] != nil {
        store.settings.cities = [
            City(id: "la", name: "Los Angeles", country: "US", tzId: "America/Los_Angeles", lat: 34.05, lon: -118.24),
            City(id: "ams", name: "Amsterdam", country: "NL", tzId: "Europe/Amsterdam", lat: 52.37, lon: 4.90),
            City(id: "sp", name: "São Paulo", country: "BR", tzId: "America/Sao_Paulo", lat: -23.55, lon: -46.63),
            City(id: "sg", name: "Singapore", country: "SG", tzId: "Asia/Singapore", lat: 1.35, lon: 103.82),
            City(id: "akl", name: "Auckland", country: "NZ", tzId: "Pacific/Auckland", lat: -36.85, lon: 174.76),
        ]
    } else if let customCount = env["CITIES_COUNT"].flatMap(Int.init), customCount > 0 {
        store.settings.cities = Array(store.catalog.prefix(customCount))
    }
    store.settings.offset = offset
    if env["USE12H"] != nil { store.settings.use12Hour = true }

    let weather = Weather(load: env["NOCACHE"] == nil && env["STRESS"] == nil)
    if env["COLD"] != nil {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .gmt
        let ds = (-1...1).map { f.string(from: date.addingTimeInterval(Double($0) * 86400)) }
        let ranges: [(Double, Double)] = [(-23.6, -12.4), (-2, 4), (8, 14), (24, 31), (36, 47)]
        let codes = [71, 61, 3, 0, 95]
        for (i, c) in store.settings.cities.enumerated() {
            let r = ranges[i % ranges.count]
            weather.temps[c.id] = DailyTemps(dates: ds, maxC: [r.1, r.1, r.1], minC: [r.0, r.0, r.0], code: codes[i % codes.count])
        }
    } else if env["OFFLINE"] == nil && (weather.temps.isEmpty || store.settings.cities.contains(where: { weather.temps[$0.id]?.code == nil })) {
        weather.refresh(cities: store.settings.cities)
        let until = Date().addingTimeInterval(10)
        while store.settings.cities.contains(where: { weather.temps[$0.id]?.code == nil }) && Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }

    let model = Carousel(offset: offset)
    let view = ClockFace(date: date, store: store, model: model, weather: weather, showHoverControls: args.count > 6, onOpenSettings: args.count > 6 ? {} : nil)
        .environment(\.colorScheme, scheme)
        .padding(24)
        .background(scheme == .dark ? Color(red: 0.30, green: 0.33, blue: 0.42) : Color(red: 0.86, green: 0.80, blue: 0.74))
    let r = ImageRenderer(content: view)
    r.scale = 2
    guard let img = r.nsImage, let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
        print("render failed")
        exit(1)
    }
    try! png.write(to: URL(fileURLWithPath: out))
    try? FileManager.default.removeItem(at: tmpURL)
    print("wrote \(out)")
}

@main
struct Main {
    static func main() {
        let args = CommandLine.arguments
        if args.count >= 2 && args[1] == "--test" {
            let failures = runMacSelfTests()
            exit(failures == 0 ? 0 : 1)
        }
        if args.count >= 5 && args[1] == "--render" {
            MainActor.assumeIsolated { renderSnapshot(args) }
            return
        }
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.run()
    }
}
