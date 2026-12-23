// Stoppuhr – eine kleine native Stoppuhr mit Timer für macOS (ab macOS 12)
// Bauen:  ./build.sh   (erzeugt Stoppuhr.app, lädt Sparkle beim ersten Mal herunter)
// Auto-Update über Sparkle, Updates kommen aus den GitHub-Releases.
//
// Tasten im Hauptfenster:
//   Leertaste = Start/Stopp   L = Runde   R = Zurücksetzen   T = Stoppuhr/Timer wechseln
//   M = Mini-Fenster ein/aus  ⌘, = Einstellungen           ⌘1 = Hauptfenster
//   ⌘2 = Timer-Tafel (mehrere beschriftbare Timer, mit Vollbild)
//
// Menüleiste: Linksklick öffnet die Uhr als Popover, Rechtsklick ein Menü.

import SwiftUI
import AppKit
import Combine
import Sparkle
import UserNotifications

// MARK: - Einstellungen

enum Prefs {
    static let showMenuBarIcon   = "showMenuBarIcon"
    static let showTimeInMenuBar = "showTimeInMenuBar"
    static let showDockIcon      = "showDockIcon"
    static let minimizeToMenuBar = "minimizeToMenuBar"
    static let showHundredths    = "showHundredths"
    static let miniAboveAll      = "miniAboveAll"
    static let appearance        = "appearance"        // system | light | dark
    static let mode              = "mode"              // stopwatch | timer
    static let timerDuration     = "timerDuration"     // Sekunden
    static let timerSound        = "timerSound"
    static let timerRepeatSound  = "timerRepeatSound"
    static let board             = "boardTimers"       // Timer-Tafel (Namen, Dauern, Farben, Symbole)
    static let accent            = "accent"            // AccentTheme
    static let accentGlow        = "accentGlow"
    static let miniStyle         = "miniStyle"         // ring | fill
    static let miniButtonsAlways = "miniButtonsAlways"
    static let recentDurations   = "recentDurations"   // zuletzt benutzte Timer-Dauern

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showMenuBarIcon: true,
            showTimeInMenuBar: true,
            showDockIcon: true,
            minimizeToMenuBar: true,
            showHundredths: true,
            miniAboveAll: false,
            appearance: AppearanceOption.system.rawValue,
            mode: ClockMode.stopwatch.rawValue,
            timerDuration: 300.0,
            timerSound: "Glass",
            timerRepeatSound: true,
            accent: "orange",
            accentGlow: true,
            miniStyle: "ring",
            miniButtonsAlways: false
        ])
    }

    static func bool(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }
}

enum AppearanceOption: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light:  return "Hell"
        case .dark:   return "Dunkel"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }
}

enum ClockMode: String, CaseIterable, Identifiable {
    case stopwatch, timer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .stopwatch: return "Stoppuhr"
        case .timer:     return "Timer"
        }
    }
}

// Zustand, den mehrere Fenster anzeigen
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var miniVisible = false
    @Published var mode: ClockMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Prefs.mode) }
    }

    private init() {
        Prefs.registerDefaults()
        mode = ClockMode(rawValue: UserDefaults.standard.string(forKey: Prefs.mode) ?? "") ?? .stopwatch
    }

    func toggleMode() {
        mode = (mode == .stopwatch) ? .timer : .stopwatch
    }
}

// MARK: - App

@main
struct StoppuhrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Die Fenster verwaltet der AppDelegate selbst (Hauptfenster, Mini-Fenster,
        // Einstellungen, Menüleiste). Diese Szene liefert nur das App-Menü.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Einstellungen …") { appDelegate.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: appDelegate.updaterController.updater)
            }
            CommandGroup(before: .windowList) {
                Button("Hauptfenster") { appDelegate.showMainWindow() }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Timer-Tafel") { appDelegate.showBoard() }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Mini-Fenster ein/aus") { appDelegate.toggleMini() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Stoppuhr/Timer wechseln") { AppState.shared.toggleMode() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Divider()
            }
        }
    }
}

// MARK: - Updates (Sparkle)

final class CheckForUpdatesViewModel: ObservableObject {
    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }
}

struct CheckForUpdatesView: View {
    @ObservedObject private var viewModel: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        self.viewModel = CheckForUpdatesViewModel(updater: updater)
    }

    var body: some View {
        Button("Nach Updates suchen …") {
            updater.checkForUpdates()
        }
        .disabled(!viewModel.canCheckForUpdates)
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!

    // Startet die automatische Update-Prüfung (Einstellungen in Info.plist)
    let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    private let sw = Stopwatch.shared
    private let countdown = CountdownTimer.shared
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var boardWindow: NSWindow?
    private var miniPanel: FloatingPanel?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var statusTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    override init() {
        Prefs.registerDefaults()
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        createMainWindow()
        applySettings()
        showMainWindow()

        // Einstellungen live übernehmen
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &cancellables)

        // Menüleisten-Anzeige bei Start/Stopp/Reset aktualisieren
        Publishers.Merge3(sw.objectWillChange, countdown.objectWillChange, BoardModel.shared.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateStatusItem() }
            }
            .store(in: &cancellables)
    }

    // App läuft weiter, wenn das Hauptfenster zu ist (Menüleiste / Mini-Fenster).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // Klick aufs Dock-Symbol holt das Hauptfenster zurück
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    // MARK: Einstellungen anwenden

    func applySettings() {
        // Erscheinungsbild
        let appearance = AppearanceOption(
            rawValue: UserDefaults.standard.string(forKey: Prefs.appearance) ?? ""
        ) ?? .system
        if NSApp.appearance?.name != appearance.nsAppearance?.name {
            NSApp.appearance = appearance.nsAppearance
        }

        let showIcon = Prefs.bool(Prefs.showMenuBarIcon)
        // Ohne Menüleisten-Symbol muss das Dock-Symbol bleiben, sonst ist die App unerreichbar
        let showDock = Prefs.bool(Prefs.showDockIcon) || !showIcon

        if showIcon { installStatusItem() } else { removeStatusItem() }

        let policy: NSApplication.ActivationPolicy = showDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            let mainWasVisible = mainWindow?.isVisible ?? false
            let settingsWereVisible = settingsWindow?.isVisible ?? false
            NSApp.setActivationPolicy(policy)
            NSApp.activate(ignoringOtherApps: true)
            if mainWasVisible { mainWindow?.makeKeyAndOrderFront(nil) }
            if settingsWereVisible { settingsWindow?.makeKeyAndOrderFront(nil) }
        }

        miniPanel?.level = Prefs.bool(Prefs.miniAboveAll) ? .statusBar : .floating
        updateStatusItem()
    }

    // MARK: Fenster im Glass-Stil

    /// Fenster mit durchscheinendem, unscharfem Hintergrund (Schreibtisch scheint durch)
    /// und transparenter Titelleiste. Der Inhalt beginnt unterhalb der Titelleiste.
    static func makeGlassWindow<V: View>(_ root: V, size: NSSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true

        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .active

        let host = NSHostingView(rootView: root)
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        window.contentView = effect

        let top: NSLayoutYAxisAnchor
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            top = guide.topAnchor
        } else {
            top = effect.topAnchor
        }
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            host.topAnchor.constraint(equalTo: top)
        ])
        window.setContentSize(size)
        return window
    }

    // MARK: Hauptfenster

    private func createMainWindow() {
        let window = AppDelegate.makeGlassWindow(ContentView(), size: NSSize(width: 360, height: 700))
        window.title = "Stoppuhr"
        window.minSize = NSSize(width: 340, height: 620)
        window.isReleasedWhenClosed = false

        let autosaveName = "StoppuhrHauptfenster2"
        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") != nil
        window.setFrameAutosaveName(autosaveName)
        if !hasSavedFrame { window.center() }

        // Gelber Knopf: je nach Einstellung in die Menüleiste statt ins Dock
        if let button = window.standardWindowButton(.miniaturizeButton) {
            button.target = self
            button.action = #selector(miniaturizeClicked(_:))
        }
        mainWindow = window
    }

    @objc private func miniaturizeClicked(_ sender: Any?) {
        if Prefs.bool(Prefs.minimizeToMenuBar), statusItem != nil {
            mainWindow?.orderOut(nil)
        } else {
            mainWindow?.miniaturize(nil)
        }
    }

    @objc func showMainWindow() {
        popover?.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard let window = mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Einstellungsfenster

    @objc func showSettings() {
        popover?.performClose(nil)
        if settingsWindow == nil {
            let controller = NSHostingController(
                rootView: SettingsView(updater: updaterController.updater)
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Einstellungen"
            window.contentViewController = controller
            window.setContentSize(controller.view.fittingSize)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Timer-Tafel

    @objc func showBoard() {
        popover?.performClose(nil)
        if boardWindow == nil {
            let window = AppDelegate.makeGlassWindow(BoardView(), size: NSSize(width: 1000, height: 640))
            window.title = "Timer-Tafel"
            window.minSize = NSSize(width: 480, height: 360)
            window.collectionBehavior = [.fullScreenPrimary]
            window.isReleasedWhenClosed = false
            let autosaveName = "StoppuhrTimerTafel"
            let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") != nil
            window.setFrameAutosaveName(autosaveName)
            if !hasSavedFrame { window.center() }
            boardWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        if boardWindow?.isMiniaturized == true { boardWindow?.deminiaturize(nil) }
        boardWindow?.makeKeyAndOrderFront(nil)
    }

    func toggleBoardFullScreen() {
        if !(boardWindow?.isVisible ?? false) { showBoard() }
        boardWindow?.toggleFullScreen(nil)
    }

    // MARK: Mini-Fenster

    @objc func toggleMini() {
        AppState.shared.miniVisible ? hideMini() : showMini()
    }

    func showMini() {
        if miniPanel == nil {
            let host = DraggableHostingView(
                rootView: MiniView(onClose: { [weak self] in self?.hideMini() })
            )
            let size = MiniView.panelSize
            host.frame = NSRect(origin: .zero, size: size)

            let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
            panel.contentView = host

            // Startposition: oben rechts auf dem aktuellen Bildschirm
            if let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 20,
                                             y: screen.maxY - size.height - 20))
            }
            miniPanel = panel
        }
        miniPanel?.level = Prefs.bool(Prefs.miniAboveAll) ? .statusBar : .floating
        miniPanel?.orderFrontRegardless()
        AppState.shared.miniVisible = true
    }

    func hideMini() {
        miniPanel?.orderOut(nil)
        AppState.shared.miniVisible = false
    }

    // MARK: Menüleiste

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        updateStatusItem()
    }

    private func removeStatusItem() {
        guard let item = statusItem else { return }
        popover?.performClose(nil)
        stopStatusTimer()
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
        // Ein in die Menüleiste minimiertes Fenster wieder zeigen
        if !(mainWindow?.isVisible ?? true) && !AppState.shared.miniVisible {
            showMainWindow()
        }
    }

    func updateStatusItem() {
        guard let button = statusItem?.button else {
            stopStatusTimer()
            return
        }

        let showTime = Prefs.bool(Prefs.showTimeInMenuBar)
        let board = BoardModel.shared
        let timerActive = countdown.state != .idle
        let alarm = countdown.state == .finished || board.hasFinished
        var symbol: String
        var title = ""

        if alarm {
            symbol = "timer"
            title = "Zeit um!"
        } else if timerActive {
            // Ein laufender Timer hat Vorrang
            symbol = "timer"
            if showTime { title = formatCountdown(countdown.remaining) }
        } else if let next = board.nextRunning {
            // Sonst der Tafel-Timer, der als Nächstes abläuft
            symbol = "timer"
            if showTime { title = formatCountdown(next.remaining) }
        } else {
            symbol = sw.isRunning ? "stopwatch.fill" : "stopwatch"
            if showTime && (sw.isRunning || sw.accumulated > 0) {
                title = formatTime(sw.elapsed, hundredths: false)
            }
        }

        if alarm {
            let image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Zeit um")
            button.image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
        } else if timerActive {
            button.image = AppDelegate.ringImage(fraction: countdown.progress)
        } else if let next = board.nextRunning {
            button.image = AppDelegate.ringImage(fraction: next.progress)
        } else {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stoppuhr")
            image?.isTemplate = true
            button.image = image
        }

        if title.isEmpty {
            button.title = ""
        } else {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            ]
            if alarm {
                attributes[.foregroundColor] = NSColor.systemRed
            }
            button.attributedTitle = NSAttributedString(string: " " + title, attributes: attributes)
        }

        let needsTicking = showTime && (sw.isRunning || countdown.state == .running || board.anyRunning)
        if needsTicking { startStatusTimer() } else { stopStatusTimer() }
    }

    /// Kleiner Ring für die Menüleiste, der sich mit der Zeit leert
    static func ringImage(fraction: Double) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            let track = NSBezierPath(ovalIn: r)
            track.lineWidth = 2.2
            NSColor.black.withAlphaComponent(0.3).setStroke()
            track.stroke()
            if fraction > 0.001 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: r.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * CGFloat(min(1, fraction)), clockwise: true)
                arc.lineWidth = 2.2
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func startStatusTimer() {
        guard statusTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.updateStatusItem()
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    private func stopStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = nil
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        if isRightClick {
            showStatusMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if let popover = popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let popover = self.popover ?? makePopover()
        self.popover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: PopoverView())
        popover.contentSize = NSSize(width: PopoverView.width, height: PopoverView.height)
        return popover
    }

    private func showStatusMenu() {
        guard let item = statusItem else { return }
        popover?.performClose(nil)
        item.menu = buildStatusMenu()
        item.button?.performClick(nil)
        item.menu = nil   // danach wieder Linksklick = Popover
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        @discardableResult
        func add(_ title: String, _ action: Selector, to target: NSMenu? = nil,
                 enabled: Bool = true, state: Bool = false) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            entry.state = state ? .on : .off
            (target ?? menu).addItem(entry)
            return entry
        }

        func header(_ title: String) {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.isEnabled = false
            menu.addItem(entry)
        }

        header("Stoppuhr")
        add(sw.isRunning ? "Stopp" : "Start", #selector(menuToggle))
        add("Runde", #selector(menuLap), enabled: sw.isRunning)
        add("Zurücksetzen", #selector(menuReset), enabled: !sw.isRunning && sw.accumulated > 0)
        menu.addItem(.separator())

        header("Timer")
        switch countdown.state {
        case .idle:
            add("Start (\(formatCountdown(countdown.duration)))", #selector(menuTimerToggle),
                enabled: countdown.duration > 0)
        case .running:
            add("Pause", #selector(menuTimerToggle))
        case .paused:
            add("Fortsetzen", #selector(menuTimerToggle))
        case .finished:
            add("Alarm beenden", #selector(menuTimerToggle))
        }
        add("Abbrechen", #selector(menuTimerReset), enabled: countdown.state != .idle)

        let presets = NSMenu()
        for minutes in CountdownTimer.presetMinutes {
            let entry = add("\(minutes) Min.", #selector(menuStartPreset(_:)), to: presets)
            entry.tag = minutes
        }
        let presetItem = NSMenuItem(title: "Timer starten mit", action: nil, keyEquivalent: "")
        presetItem.submenu = presets
        menu.addItem(presetItem)
        menu.addItem(.separator())

        add("Hauptfenster anzeigen", #selector(showMainWindow))
        add("Timer-Tafel (mehrere Timer)", #selector(showBoard))
        add("Mini-Fenster", #selector(toggleMini), state: AppState.shared.miniVisible)
        menu.addItem(.separator())
        add("Einstellungen …", #selector(showSettings))
        add("Nach Updates suchen …", #selector(menuCheckForUpdates))
        menu.addItem(.separator())
        add("Stoppuhr beenden", #selector(menuQuit))
        return menu
    }

    @objc private func menuToggle() { sw.toggle() }
    @objc private func menuLap() { sw.lap() }
    @objc private func menuReset() { sw.reset() }
    @objc private func menuTimerToggle() { countdown.toggle() }
    @objc private func menuTimerReset() { countdown.reset() }
    @objc private func menuStartPreset(_ sender: NSMenuItem) {
        AppState.shared.mode = .timer
        countdown.start(minutes: sender.tag)
    }
    @objc private func menuCheckForUpdates() { updaterController.checkForUpdates(nil) }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}

// MARK: - Schwebendes Fenster

final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)

        isFloatingPanel = true
        level = .floating                 // über normalen Fenstern
        collectionBehavior = [
            .canJoinAllSpaces,            // auf allen Schreibtischen
            .fullScreenAuxiliary,         // auch über Vollbild-Apps
            .stationary,                  // bleibt bei Mission Control / Stage Manager stehen
            .ignoresCycle                 // taucht nicht in ⌘` auf
        ]
        hidesOnDeactivate = false         // bleibt sichtbar, wenn andere App aktiv ist
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
    }

    // Klicks auf die Knöpfe funktionieren, ohne die gerade aktive App zu verdrängen
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// Erlaubt das Verschieben des Fensters durch Ziehen am Hintergrund
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

// MARK: - Modell: Stoppuhr

private var systemUptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

struct Lap: Identifiable {
    let id = UUID()
    let number: Int
    let split: TimeInterval   // Dauer dieser Runde
    let total: TimeInterval   // Gesamtzeit beim Rundenende
}

final class Stopwatch: ObservableObject {
    static let shared = Stopwatch()

    @Published private(set) var isRunning = false
    @Published private(set) var laps: [Lap] = []
    @Published private(set) var accumulated: TimeInterval = 0

    private var startUptime: TimeInterval?
    private var lastLapTotal: TimeInterval = 0

    /// Zeit seit der letzten Runde
    var currentLap: TimeInterval { elapsed - lastLapTotal }

    var elapsed: TimeInterval {
        if let start = startUptime {
            return accumulated + (systemUptime - start)
        }
        return accumulated
    }

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        guard !isRunning else { return }
        startUptime = systemUptime
        isRunning = true
    }

    func stop() {
        guard isRunning, let start = startUptime else { return }
        accumulated += systemUptime - start
        startUptime = nil
        isRunning = false
    }

    func lap() {
        guard isRunning else { return }
        let total = elapsed
        laps.insert(Lap(number: laps.count + 1, split: total - lastLapTotal, total: total), at: 0)
        lastLapTotal = total
    }

    func reset() {
        stop()
        accumulated = 0
        lastLapTotal = 0
        laps = []
    }
}

// MARK: - Modell: Timer

final class CountdownTimer: ObservableObject {
    static let shared = CountdownTimer()
    static let presetMinutes = [1, 3, 5, 10, 15, 20, 30, 45]

    enum State { case idle, running, paused, finished }

    @Published private(set) var state: State = .idle
    @Published var duration: TimeInterval {
        didSet { UserDefaults.standard.set(duration, forKey: Prefs.timerDuration) }
    }
    /// Zuletzt gestartete Dauern (neueste zuerst, höchstens 4)
    @Published private(set) var recents: [TimeInterval] = []

    private var endUptime: TimeInterval?
    private var pausedRemaining: TimeInterval = 0
    private var fireTimer: Timer?
    private var askedForNotifications = false

    private init() {
        Prefs.registerDefaults()
        duration = max(0, UserDefaults.standard.double(forKey: Prefs.timerDuration))
        recents = (UserDefaults.standard.array(forKey: Prefs.recentDurations) as? [Double]) ?? []
    }

    private func remember(_ d: TimeInterval) {
        var list = recents.filter { $0 != d }
        list.insert(d, at: 0)
        recents = Array(list.prefix(4))
        UserDefaults.standard.set(recents, forKey: Prefs.recentDurations)
    }

    var remaining: TimeInterval {
        switch state {
        case .idle:     return duration
        case .running:  return max(0, (endUptime ?? systemUptime) - systemUptime)
        case .paused:   return pausedRemaining
        case .finished: return 0
        }
    }

    /// 1 = voll, 0 = abgelaufen
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, remaining / duration))
    }

    func toggle() {
        switch state {
        case .idle, .paused: start()
        case .running:       pause()
        case .finished:      reset()
        }
    }

    func start() {
        switch state {
        case .idle:
            guard duration > 0 else { return }
            remember(duration)
            schedule(duration)
        case .paused:
            schedule(pausedRemaining)
        case .finished:
            guard duration > 0 else { return }
            schedule(duration)
            TimerAlarm.stopIfIdle()
        case .running:
            return
        }
        requestNotificationPermission()
    }

    func start(minutes: Int) {
        reset()
        duration = TimeInterval(minutes * 60)
        start()
    }

    func pause() {
        guard state == .running else { return }
        pausedRemaining = remaining
        fireTimer?.invalidate()
        fireTimer = nil
        endUptime = nil
        state = .paused
    }

    func reset() {
        fireTimer?.invalidate()
        fireTimer = nil
        endUptime = nil
        pausedRemaining = 0
        state = .idle
        TimerAlarm.stopIfIdle()
    }

    private func schedule(_ seconds: TimeInterval) {
        endUptime = systemUptime + seconds
        state = .running
        fireTimer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.checkFinished()
        }
        RunLoop.main.add(timer, forMode: .common)
        fireTimer = timer
    }

    private func checkFinished() {
        guard state == .running else { return }
        let rest = remaining
        if rest > 0.05 {
            schedule(rest)      // zu früh gefeuert (z. B. nach Ruhezustand) – nachstellen
            return
        }
        fireTimer = nil
        endUptime = nil
        state = .finished
        TimerAlarm.start()
    }

    func requestNotificationPermission() {
        guard !askedForNotifications else { return }
        askedForNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}

// Ton und Mitteilung, wenn der Timer abläuft
enum TimerAlarm {
    static let sounds = ["Glass", "Ping", "Hero", "Submarine", "Funk", "Purr",
                         "Blow", "Bottle", "Frog", "Morse", "Pop", "Sosumi", "Tink", "Basso"]

    private static var repeatTimer: Timer?
    private static var sound: NSSound?
    private static var startedAt: Date?

    /// Startet Ton und Mitteilung. Läuft schon ein Alarm (anderer Timer), wird er verlängert.
    static func start(title: String = "Timer abgelaufen", body: String? = nil) {
        TimerAlarm.notify(
            title: title,
            body: body ?? "Die eingestellte Zeit (\(formatCountdown(CountdownTimer.shared.duration))) ist um."
        )
        TimerAlarm.play()
        NSApp.requestUserAttention(.criticalRequest)

        startedAt = Date()
        guard Prefs.bool(Prefs.timerRepeatSound), repeatTimer == nil else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { _ in
            // Höchstens eine Minute lang wiederholen
            if let start = TimerAlarm.startedAt, Date().timeIntervalSince(start) > 60 {
                TimerAlarm.stop()
            } else {
                TimerAlarm.play()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    /// Beendet den Alarm nur, wenn kein Timer (einzeln oder auf der Tafel) mehr abgelaufen ist
    static func stopIfIdle() {
        if CountdownTimer.shared.state == .finished || BoardModel.shared.hasFinished { return }
        TimerAlarm.stop()
    }

    static func stop() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        startedAt = nil
        sound?.stop()
        sound = nil
    }

    static func play(_ name: String? = nil) {
        let soundName = name ?? UserDefaults.standard.string(forKey: Prefs.timerSound) ?? "Glass"
        sound?.stop()
        sound = NSSound(named: NSSound.Name(soundName))
        sound?.play()
    }

    private static func notify(title: String, body: String) {
        guard !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: "timer-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

// MARK: - Formatierung

func formatTime(_ t: TimeInterval, hundredths: Bool = true) -> String {
    let cs = Int((max(0, t) * 100).rounded(.down))   // Hundertstel
    let h = cs / 360_000
    let m = (cs / 6_000) % 60
    let s = (cs / 100) % 60
    let c = cs % 100
    if hundredths {
        if h > 0 { return String(format: "%d:%02d:%02d,%02d", h, m, s, c) }
        return String(format: "%02d:%02d,%02d", m, s, c)
    }
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%02d:%02d", m, s)
}

/// Countdown in ganzen Sekunden, aufgerundet (zeigt 00:01 bis zum Ende)
func formatCountdown(_ t: TimeInterval) -> String {
    let total = Int(max(0, t).rounded(.up))
    let h = total / 3600
    let m = (total / 60) % 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%02d:%02d", m, s)
}

// MARK: - Glas-Optik (Liquid Glass ab macOS 26, sonst Milchglas)

extension View {
    /// Liquid Glass ab macOS 26, auf älteren Systemen ein Material mit leichter Lichtkante
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if let tint = tint {
                self.glassEffect(.regular.tint(tint), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(
                    ZStack {
                        shape.fill(.regularMaterial)
                        shape.fill(tint ?? Color.clear)
                    }
                )
                .overlay(shape.stroke(Color.white.opacity(0.22), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
        }
    }

    /// Glas-Knöpfe ab macOS 26, sonst Standard-Knöpfe
    @ViewBuilder
    func glassButtons() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self
        }
    }
}

// MARK: - Akzentfarben, Schimmer, Haptik

enum AccentTheme: String, CaseIterable, Identifiable {
    case orange, blue, green, purple, rose, graphite
    var id: String { rawValue }

    var title: String {
        switch self {
        case .orange:   return "Orange"
        case .blue:     return "Blau"
        case .green:    return "Grün"
        case .purple:   return "Lila"
        case .rose:     return "Rosé"
        case .graphite: return "Graphit"
        }
    }

    var color: Color {
        switch self {
        case .orange:   return Color(red: 1.00, green: 0.48, blue: 0.18)
        case .blue:     return Color(red: 0.04, green: 0.52, blue: 1.00)
        case .green:    return Color(red: 0.19, green: 0.70, blue: 0.35)
        case .purple:   return Color(red: 0.61, green: 0.36, blue: 0.96)
        case .rose:     return Color(red: 0.88, green: 0.38, blue: 0.49)
        case .graphite: return Color(red: 0.42, green: 0.45, blue: 0.50)
        }
    }

    static func from(_ raw: String) -> AccentTheme { AccentTheme(rawValue: raw) ?? .orange }
}

enum MiniStyle: String, CaseIterable, Identifiable {
    case ring, fill
    var id: String { rawValue }
    var title: String { self == .ring ? "Ring" : "Füllung" }
}

/// Dezenter Farbschimmer in der Akzentfarbe hinter dem Glas
struct AccentGlow: View {
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue
    @AppStorage(Prefs.accentGlow) private var glow = true

    var body: some View {
        let c = AccentTheme.from(accentRaw).color
        ZStack {
            if glow {
                RadialGradient(colors: [c.opacity(0.20), .clear], center: .top, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [c.opacity(0.09), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 380)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.4), value: accentRaw)
    }
}

enum Haptics {
    /// Leichtes Klicken auf Trackpads mit Force Touch
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
    static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

extension View {
    /// Ziffern rollen beim Wechsel weich weiter (ab macOS 14)
    @ViewBuilder
    func rollingDigits<V: Equatable>(_ value: V, down: Bool = false) -> some View {
        if #available(macOS 14.0, *) {
            self
                .contentTransition(.numericText(countsDown: down))
                .animation(.snappy(duration: 0.25), value: value)
        } else {
            self
        }
    }
}

/// Farbe eines Countdowns je nach verbleibendem Anteil: grün → orange → rot
func countdownColor(_ fraction: Double) -> Color {
    if fraction > 0.5 { return Color(red: 0.20, green: 0.78, blue: 0.35) }
    if fraction > 0.2 { return Color(red: 1.00, green: 0.62, blue: 0.04) }
    return Color(red: 1.00, green: 0.27, blue: 0.23)
}

private let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

func shortDuration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    if s % 60 == 0 { return "\(s / 60) Min." }
    return formatCountdown(t)
}

// MARK: - Gemeinsame Bausteine

struct ModePicker: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        Picker("Modus", selection: $state.mode) {
            ForEach(ClockMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

/// Großer Zeittext, Hundertstel kleiner und gedämpft
struct BigTime: View {
    let text: String
    let size: CGFloat
    var weight: Font.Weight = .light
    var color: Color = .primary

    var body: some View {
        if let comma = text.lastIndex(of: ",") {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(text[..<comma])
                    .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
                Text(text[comma...])
                    .font(.system(size: size * 0.58, weight: weight, design: .rounded).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        } else {
            Text(text)
                .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

/// Strichskala wie bei einer Uhr
struct DialTicks: View {
    var count: Int = 60
    var majorEvery: Int = 5

    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    let major = i % majorEvery == 0
                    Capsule()
                        .fill(Color.primary.opacity(major ? 0.5 : 0.2))
                        .frame(width: major ? 2.4 : 1.3, height: major ? r * 0.11 : r * 0.06)
                        .offset(y: -r + (major ? r * 0.055 : r * 0.03))
                        .rotationEffect(.degrees(Double(i) / Double(count) * 360))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
    }
}

/// Zifferblatt der Stoppuhr: Sekundenring mit Leuchtpunkt, Gesamtzeit, laufende Runde
struct StopwatchDial: View {
    @ObservedObject var sw: Stopwatch
    var diameter: CGFloat
    @AppStorage(Prefs.showHundredths) private var showHundredths = true
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue

    var body: some View {
        let accent = AccentTheme.from(accentRaw).color
        let line = max(3, diameter * 0.022)
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: line)
                .padding(line / 2)
            DialTicks()
                .padding(diameter * 0.075 + line / 2)
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !sw.isRunning)) { _ in
                let elapsed = sw.elapsed
                let fraction = elapsed.truncatingRemainder(dividingBy: 60) / 60
                ZStack {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(line / 2)
                    Circle()
                        .fill(Color.white)
                        .frame(width: line * 2.4, height: line * 2.4)
                        .overlay(Circle().stroke(accent, lineWidth: line * 0.7))
                        .shadow(color: accent.opacity(0.7), radius: line * 1.2)
                        .offset(y: -(diameter - line) / 2)
                        .rotationEffect(.degrees(fraction * 360))
                        .opacity(elapsed > 0 ? 1 : 0)
                    VStack(spacing: diameter * 0.025) {
                        Text("GESAMT")
                            .font(.system(size: max(9, diameter * 0.042), weight: .semibold))
                            .tracking(1.2)
                            .foregroundColor(.secondary)
                        BigTime(text: formatTime(elapsed, hundredths: showHundredths), size: diameter * 0.18)
                        if sw.isRunning || !sw.laps.isEmpty {
                            Text("Runde \(sw.laps.count + 1) · \(formatTime(sw.currentLap, hundredths: showHundredths))")
                                .font(.system(size: max(10, diameter * 0.047)).monospacedDigit())
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                    .padding(diameter * 0.16)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Timer-Zifferblatt: Ring in Ampelfarben, im Leerlauf Dauer per Ziehen einstellbar
struct TimerDial: View {
    @ObservedObject var timer: CountdownTimer
    var diameter: CGFloat
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue
    @State private var lastDragMinutes: Int?

    var body: some View {
        let accent = AccentTheme.from(accentRaw).color
        let line = max(6, diameter * 0.055)
        let animating = timer.state == .running || timer.state == .finished
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { context in
            let rest = timer.remaining
            let idle = timer.state == .idle
            let fraction: Double = idle ? min(1, timer.duration / 3600) : timer.progress
            let ringColor: Color = idle ? accent : countdownColor(timer.progress)
            let t = context.date.timeIntervalSinceReferenceDate
            let pulse = timer.state == .running && rest <= 10 && rest > 0
            let pulseScale: CGFloat = pulse ? 1 + 0.025 * CGFloat(sin(t * 2 * .pi)) : 1
            let blinkOff = timer.state == .finished && Int(t * 2) % 2 == 0

            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.09), lineWidth: line)
                    .padding(line / 2)
                Circle()
                    .trim(from: 0, to: max(0.0005, fraction))
                    .stroke(
                        LinearGradient(colors: [ringColor.opacity(0.75), ringColor],
                                       startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: line, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .padding(line / 2)
                    .shadow(color: ringColor.opacity(0.35), radius: line * 0.7)
                    .animation(.easeInOut(duration: 0.6), value: ringColor)
                if idle {
                    Circle()
                        .fill(Color.white)
                        .frame(width: line * 1.5, height: line * 1.5)
                        .shadow(color: Color.black.opacity(0.3), radius: 3, x: 0, y: 1)
                        .offset(y: -(diameter - line) / 2)
                        .rotationEffect(.degrees(fraction * 360))
                }
                VStack(spacing: 4) {
                    BigTime(text: formatCountdown(rest), size: diameter * 0.2,
                            color: timer.state == .finished ? .red : .primary)
                        .rollingDigits(Int(rest.rounded(.up)), down: true)
                        .opacity(blinkOff ? 0.3 : 1)
                    Text(subtitle)
                        .font(.system(size: max(10, diameter * 0.05), weight: timer.state == .finished ? .semibold : .regular))
                        .foregroundColor(timer.state == .finished ? .red : .secondary)
                    if timer.state == .running {
                        Label("Fertig um \(clockFormatter.string(from: Date().addingTimeInterval(rest))) Uhr",
                              systemImage: "bell")
                            .font(.system(size: max(10, diameter * 0.045)))
                            .foregroundColor(.secondary)
                    } else if idle {
                        Text("Am Ring ziehen zum Einstellen")
                            .font(.system(size: max(9, diameter * 0.04)))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(diameter * 0.15)
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(pulseScale)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(dragGesture)
    }

    private var subtitle: String {
        switch timer.state {
        case .finished: return "Zeit ist um!"
        case .paused:   return "Pausiert · von \(formatCountdown(timer.duration))"
        case .idle:     return "Dauer"
        case .running:  return "von \(formatCountdown(timer.duration))"
        }
    }

    // Im Leerlauf: Winkel am Ring = Minuten (eine Runde = 60 Minuten)
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard timer.state == .idle else { return }
                let dx = value.location.x - diameter / 2
                let dy = value.location.y - diameter / 2
                guard (dx * dx + dy * dy).squareRoot() > diameter * 0.3 else { return }
                var angle = atan2(dx, -dy)
                if angle < 0 { angle += 2 * .pi }
                var minutes = Int((angle / (2 * .pi) * 60).rounded())
                if let last = lastDragMinutes {
                    if last >= 45 && minutes < 15 { minutes = 60 }      // nicht über 12 Uhr hinaus springen
                    if last <= 15 && minutes > 45 { minutes = 1 }
                }
                minutes = max(1, min(60, minutes))
                if minutes != lastDragMinutes {
                    lastDragMinutes = minutes
                    timer.duration = TimeInterval(minutes * 60)
                    Haptics.tick()
                }
            }
            .onEnded { _ in lastDragMinutes = nil }
    }
}

/// Kleine Glaskapsel als Auswahlknopf
struct ChipButtonStyle: ButtonStyle {
    let selected: Bool
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: selected ? .semibold : .medium).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(selected ? accent : .primary)
            .glassSurface(in: Capsule(), tint: selected ? accent.opacity(0.28) : nil)
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct PresetChips: View {
    @ObservedObject var timer: CountdownTimer
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue
    private let minutes = [1, 3, 5, 10, 15, 30]

    var body: some View {
        let accent = AccentTheme.from(accentRaw).color
        HStack(spacing: 6) {
            ForEach(minutes, id: \.self) { m in
                Button(m == 1 ? "1 Min." : "\(m)") {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        timer.duration = TimeInterval(m * 60)
                    }
                }
                .buttonStyle(ChipButtonStyle(selected: timer.duration == TimeInterval(m * 60), accent: accent))
            }
        }
        .disabled(timer.state != .idle)
        .opacity(timer.state == .idle ? 1 : 0.45)
    }
}

struct RecentChips: View {
    @ObservedObject var timer: CountdownTimer
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue

    var body: some View {
        let accent = AccentTheme.from(accentRaw).color
        if !timer.recents.isEmpty && timer.state == .idle {
            VStack(alignment: .leading, spacing: 6) {
                Text("ZULETZT BENUTZT")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)
                HStack(spacing: 6) {
                    ForEach(timer.recents, id: \.self) { d in
                        Button(shortDuration(d)) {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { timer.duration = d }
                        }
                        .buttonStyle(ChipButtonStyle(selected: timer.duration == d, accent: accent))
                    }
                }
            }
            .transition(.opacity)
        }
    }
}

struct DurationPicker: View {
    @ObservedObject var timer: CountdownTimer

    private var hours: Binding<Int> {
        Binding(get: { Int(timer.duration) / 3600 },
                set: { setDuration(h: $0, m: minutesValue, s: secondsValue) })
    }
    private var minutes: Binding<Int> {
        Binding(get: { minutesValue },
                set: { setDuration(h: Int(timer.duration) / 3600, m: $0, s: secondsValue) })
    }
    private var seconds: Binding<Int> {
        Binding(get: { secondsValue },
                set: { setDuration(h: Int(timer.duration) / 3600, m: minutesValue, s: $0) })
    }
    private var minutesValue: Int { (Int(timer.duration) / 60) % 60 }
    private var secondsValue: Int { Int(timer.duration) % 60 }

    private func setDuration(h: Int, m: Int, s: Int) {
        timer.duration = TimeInterval(h * 3600 + m * 60 + s)
    }

    var body: some View {
        HStack(spacing: 4) {
            unit(hours, range: 0..<24, label: "Std.")
            unit(minutes, range: 0..<60, label: "Min.")
            unit(seconds, range: 0..<60, label: "Sek.")
        }
        .controlSize(.small)
    }

    private func unit(_ value: Binding<Int>, range: Range<Int>, label: String) -> some View {
        HStack(spacing: 2) {
            Picker(label, selection: value) {
                ForEach(range, id: \.self) { n in
                    Text(String(format: "%02d", n)).tag(n)
                }
            }
            .labelsHidden()
            .frame(width: 56)
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

/// Runder Glasknopf mit Symbol und Beschriftung darunter
struct IconRoundButton: View {
    let symbol: String
    let label: String
    let color: Color
    var size: CGFloat = 74
    var disabled: Bool = false
    var spaceShortcut: Bool = false
    let action: () -> Void

    var body: some View {
        let button = Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.31, weight: .semibold))
        }
        .buttonStyle(RoundButtonStyle(color: color, size: size))
        .accessibilityLabel(label)
        .help(label)

        VStack(spacing: 6) {
            if spaceShortcut {
                button.keyboardShortcut(.space, modifiers: [])
            } else {
                button
            }
            Text(label)
                .font(.system(size: max(11, size * 0.15), weight: .medium))
                .foregroundColor(.secondary)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

struct ControlButtons: View {
    @ObservedObject var sw: Stopwatch
    var size: CGFloat = 74
    var spacing: CGFloat = 56

    var body: some View {
        HStack(spacing: spacing) {
            IconRoundButton(symbol: sw.isRunning ? "flag.fill" : "arrow.counterclockwise",
                            label: sw.isRunning ? "Runde" : "Zurücksetzen",
                            color: .gray, size: size,
                            disabled: !sw.isRunning && sw.accumulated == 0) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    sw.isRunning ? sw.lap() : sw.reset()
                }
            }
            IconRoundButton(symbol: sw.isRunning ? "pause.fill" : "play.fill",
                            label: sw.isRunning ? "Stopp" : "Start",
                            color: sw.isRunning ? .red : .green, size: size,
                            spaceShortcut: true) {
                sw.toggle()
            }
        }
    }
}

struct TimerButtons: View {
    @ObservedObject var timer: CountdownTimer
    var size: CGFloat = 74
    var spacing: CGFloat = 56

    private var main: (symbol: String, label: String, color: Color) {
        switch timer.state {
        case .idle:     return ("play.fill", "Start", .green)
        case .running:  return ("pause.fill", "Pause", .orange)
        case .paused:   return ("play.fill", "Weiter", .green)
        case .finished: return ("checkmark", "OK", .red)
        }
    }

    var body: some View {
        HStack(spacing: spacing) {
            IconRoundButton(symbol: "xmark", label: "Abbrechen", color: .gray, size: size,
                            disabled: timer.state == .idle) {
                timer.reset()
            }
            IconRoundButton(symbol: main.symbol, label: main.label, color: main.color, size: size,
                            disabled: timer.state == .idle && timer.duration == 0,
                            spaceShortcut: true) {
                timer.toggle()
            }
        }
    }
}

struct LapRow: View {
    enum Kind { case normal, fastest, slowest }
    let lap: Lap
    let fraction: Double
    let kind: Kind
    let hundredths: Bool

    var body: some View {
        let color: Color = kind == .fastest ? .green : kind == .slowest ? .red : .primary
        HStack(spacing: 10) {
            Text("Runde \(lap.number)")
                .foregroundColor(.secondary)
                .frame(width: 66, alignment: .leading)
            GeometryReader { g in
                Capsule()
                    .fill(kind == .normal ? Color.primary.opacity(0.18) : color.opacity(0.8))
                    .frame(width: max(4, g.size.width * fraction), height: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 14)
            Image(systemName: kind == .fastest ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 8))
                .foregroundColor(color)
                .opacity(kind == .normal ? 0 : 1)
            Text(formatTime(lap.split, hundredths: hundredths))
                .font(.system(size: 13, weight: kind == .normal ? .regular : .semibold).monospacedDigit())
                .foregroundColor(color)
                .frame(width: 78, alignment: .trailing)
        }
        .font(.system(size: 13))
        .padding(.vertical, 7)
    }
}

struct LapList: View {
    @ObservedObject var sw: Stopwatch
    var compact: Bool = false
    @AppStorage(Prefs.showHundredths) private var showHundredths = true

    var body: some View {
        let splits = sw.laps.map(\.split)
        let maxSplit = splits.max() ?? 1
        let minSplit = splits.min() ?? 0
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(sw.laps) { lap in
                    LapRow(lap: lap,
                           fraction: maxSplit > 0 ? lap.split / maxSplit : 0,
                           kind: kind(lap.split, min: minSplit, max: maxSplit),
                           hundredths: showHundredths)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    if lap.id != sw.laps.last?.id {
                        Divider().opacity(0.5)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
        .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, compact ? 0 : 16)
        .padding(.bottom, compact ? 0 : 4)
    }

    private func kind(_ s: TimeInterval, min: TimeInterval, max: TimeInterval) -> LapRow.Kind {
        guard sw.laps.count >= 2 else { return .normal }
        if s == min { return .fastest }
        if s == max { return .slowest }
        return .normal
    }
}

struct RoundButtonStyle: ButtonStyle {
    let color: Color
    var size: CGFloat = 74

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.145, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .foregroundColor(color)
            .frame(width: size, height: size)
            .glassSurface(in: Circle(), tint: color.opacity(configuration.isPressed ? 0.36 : 0.20))
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.5), value: configuration.isPressed)
            .contentShape(Circle())
    }
}

// MARK: - Inhalte der beiden Modi

struct StopwatchPanel: View {
    @ObservedObject private var sw = Stopwatch.shared
    var compact: Bool = false
    var dial: CGFloat = 240

    var body: some View {
        VStack(spacing: compact ? 12 : 18) {
            StopwatchDial(sw: sw, diameter: dial)
            ControlButtons(sw: sw, size: compact ? 58 : 72, spacing: compact ? 40 : 56)
            if sw.laps.isEmpty {
                Spacer(minLength: 0)
                Text(compact ? "Noch keine Runden"
                             : "Leertaste: Start/Stopp · L: Runde · R: Zurücksetzen\nT: Timer · M: Mini-Fenster")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Spacer(minLength: 0)
            } else {
                LapList(sw: sw, compact: compact)
            }
        }
    }
}

struct TimerPanel: View {
    @ObservedObject private var timer = CountdownTimer.shared
    var compact: Bool = false
    var dial: CGFloat = 240

    var body: some View {
        VStack(spacing: compact ? 10 : 14) {
            PresetChips(timer: timer)
            TimerDial(timer: timer, diameter: dial)
            if timer.state == .idle && !compact {
                DurationPicker(timer: timer)
                    .transition(.opacity)
            }
            TimerButtons(timer: timer, size: compact ? 58 : 72, spacing: compact ? 40 : 56)
            if !compact {
                RecentChips(timer: timer)
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: timer.state)
    }
}

// MARK: - Hauptfenster

struct ContentView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        GeometryReader { geo in
            let dial = max(150, min(geo.size.width - 80, geo.size.height * 0.40))
            VStack(spacing: 16) {
                ModePicker()
                    .padding(.horizontal, 50)
                    .padding(.top, 10)

                ZStack {
                    switch state.mode {
                    case .stopwatch:
                        StopwatchPanel(dial: dial)
                            .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                    case .timer:
                        TimerPanel(dial: dial)
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .move(edge: .trailing).combined(with: .opacity)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                HStack(spacing: 18) {
                    Button {
                        AppDelegate.shared.toggleMini()
                    } label: {
                        Label(state.miniVisible ? "Mini ausblenden" : "Mini-Fenster", systemImage: "pip")
                    }
                    .help("Schwebendes Mini-Fenster, immer im Vordergrund (M)")

                    Button {
                        AppDelegate.shared.showBoard()
                    } label: {
                        Label("Timer-Tafel", systemImage: "square.grid.2x2")
                    }
                    .help("Mehrere beschriftbare Timer gleichzeitig, auch im Vollbild (⌘2)")
                }
                .glassButtons()
                .padding(.bottom, 14)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: state.mode)
        .background(AccentGlow())
        .frame(minWidth: 340, idealWidth: 360, minHeight: 620, idealHeight: 700)
        .background(shortcutButtons)
    }

    // Unsichtbare Knöpfe, damit L, R, T und M als Tastenkürzel funktionieren
    private var shortcutButtons: some View {
        ZStack {
            Button("Runde") {
                if state.mode == .stopwatch {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { Stopwatch.shared.lap() }
                }
            }
            .keyboardShortcut("l", modifiers: [])

            Button("Zurücksetzen") {
                switch state.mode {
                case .stopwatch:
                    if !Stopwatch.shared.isRunning {
                        withAnimation { Stopwatch.shared.reset() }
                    }
                case .timer:
                    CountdownTimer.shared.reset()
                }
            }
            .keyboardShortcut("r", modifiers: [])

            Button("Modus wechseln") { state.toggleMode() }
                .keyboardShortcut("t", modifiers: [])

            Button("Mini-Fenster") { AppDelegate.shared.toggleMini() }
                .keyboardShortcut("m", modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: - Popover in der Menüleiste

struct PopoverView: View {
    static let width: CGFloat = 310
    static let height: CGFloat = 540

    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 12) {
            ModePicker()
                .padding(.horizontal, 30)

            ZStack {
                switch state.mode {
                case .stopwatch:
                    StopwatchPanel(compact: true, dial: 200)
                        .transition(.opacity)
                case .timer:
                    TimerPanel(compact: true, dial: 200)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            HStack(spacing: 14) {
                Button { AppDelegate.shared.showMainWindow() } label: {
                    Image(systemName: "macwindow")
                }
                .help("Hauptfenster anzeigen")

                Button { AppDelegate.shared.toggleMini() } label: {
                    Image(systemName: state.miniVisible ? "pip.fill" : "pip")
                }
                .help(state.miniVisible ? "Mini-Fenster ausblenden" : "Mini-Fenster anzeigen")

                Button { AppDelegate.shared.showBoard() } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .help("Timer-Tafel (mehrere Timer)")

                Spacer()

                Button { AppDelegate.shared.showSettings() } label: {
                    Image(systemName: "gearshape")
                }
                .help("Einstellungen")

                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .help("Stoppuhr beenden")
            }
            .font(.system(size: 15))
            .buttonStyle(.borderless)
        }
        .padding(16)
        .animation(.easeInOut(duration: 0.25), value: state.mode)
        .background(AccentGlow())
        .frame(width: PopoverView.width, height: PopoverView.height)
    }
}

// MARK: - Mini-Fenster (Kapsel)

struct MiniRing: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 30, height: 30)
    }
}

struct MiniView: View {
    /// Feste Größe des (durchsichtigen) Fensters; die Kapsel wächst darin nach links
    static let panelSize = NSSize(width: 380, height: 86)

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var sw = Stopwatch.shared
    @ObservedObject private var timer = CountdownTimer.shared
    @AppStorage(Prefs.miniStyle) private var styleRaw = MiniStyle.ring.rawValue
    @AppStorage(Prefs.miniButtonsAlways) private var buttonsAlways = false
    @AppStorage(Prefs.showHundredths) private var showHundredths = true
    @AppStorage(Prefs.accent) private var accentRaw = AccentTheme.orange.rawValue
    @State private var hovering = false
    var onClose: () -> Void

    private struct Info {
        var text: String
        var fraction: Double
        var color: Color
        var finished: Bool
    }

    private var ticking: Bool {
        state.mode == .stopwatch ? sw.isRunning : (timer.state == .running || timer.state == .finished)
    }

    private func info() -> Info {
        let accent = AccentTheme.from(accentRaw).color
        switch state.mode {
        case .stopwatch:
            let e = sw.elapsed
            return Info(text: formatTime(e, hundredths: showHundredths),
                        fraction: e > 0 ? e.truncatingRemainder(dividingBy: 60) / 60 : 0,
                        color: accent, finished: false)
        case .timer:
            if timer.state == .finished {
                return Info(text: "00:00", fraction: 0, color: .red, finished: true)
            }
            if timer.state == .idle {
                return Info(text: formatCountdown(timer.duration), fraction: 1, color: accent, finished: false)
            }
            return Info(text: formatCountdown(timer.remaining), fraction: timer.progress,
                        color: countdownColor(timer.progress), finished: false)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            capsule
        }
        .padding(.horizontal, 10)
        .frame(width: MiniView.panelSize.width, height: MiniView.panelSize.height)
    }

    private var capsule: some View {
        let style = MiniStyle(rawValue: styleRaw) ?? .ring
        let showButtons = hovering || buttonsAlways
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !ticking)) { context in
            let i = info()
            let pulse = i.finished ? 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 4) : 0
            HStack(spacing: 10) {
                if i.finished {
                    Text("Zeit um!")
                        .font(.system(size: 20, weight: .bold))
                } else {
                    if style == .ring {
                        MiniRing(fraction: i.fraction, color: i.color)
                    }
                    if state.mode == .stopwatch && style == .ring {
                        Text("Stoppuhr")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    BigTime(text: i.text, size: 24, weight: .medium, color: .white)
                        .fixedSize()
                }
                if showButtons || i.finished {
                    buttons(finished: i.finished)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.leading, style == .ring && !i.finished ? 12 : 22)
            .padding(.trailing, (showButtons || i.finished) ? 8 : 22)
            .frame(height: 52)
            .background(
                GeometryReader { g in
                    HStack(spacing: 0) {
                        LinearGradient(colors: [i.color.opacity(0.85), i.color.opacity(0.6)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * CGFloat(i.fraction))
                        Spacer(minLength: 0)
                    }
                }
                .opacity(style == .fill && !i.finished ? 1 : 0)
                .clipShape(Capsule())
            )
            .background(Capsule().fill(Color.red.opacity(i.finished ? 0.85 : 0)))
            .glassSurface(in: Capsule(), tint: Color.black.opacity(0.45))
            .shadow(color: Color.red.opacity(i.finished ? 0.35 * pulse : 0), radius: 14)
            .foregroundColor(.white)
            .animation(.easeInOut(duration: 0.4), value: i.color)
        }
        .onHover { h in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { hovering = h }
        }
        .contextMenu {
            Button(state.mode == .stopwatch ? "Zum Timer wechseln" : "Zur Stoppuhr wechseln") { state.toggleMode() }
            Picker("Darstellung", selection: $styleRaw) {
                ForEach(MiniStyle.allCases) { s in Text(s.title).tag(s.rawValue) }
            }
            Toggle("Knöpfe immer anzeigen", isOn: $buttonsAlways)
            Divider()
            Button("Mini-Fenster schließen", action: onClose)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: showButtons)
    }

    private func miniButton(_ symbol: String, _ help: String, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(tint ?? .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill((tint ?? Color.white).opacity(0.2)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func buttons(finished: Bool) -> some View {
        HStack(spacing: 6) {
            if finished {
                miniButton("checkmark", "Alarm beenden", tint: .white) { timer.reset() }
            } else if state.mode == .stopwatch {
                miniButton(sw.isRunning ? "pause.fill" : "play.fill", sw.isRunning ? "Stopp" : "Start",
                           tint: sw.isRunning ? .red : .green) { sw.toggle() }
                miniButton(sw.isRunning ? "flag.fill" : "arrow.counterclockwise",
                           sw.isRunning ? "Runde" : "Zurücksetzen") {
                    sw.isRunning ? sw.lap() : sw.reset()
                }
            } else {
                miniButton(timer.state == .running ? "pause.fill" : "play.fill",
                           timer.state == .running ? "Pause" : "Start",
                           tint: timer.state == .running ? .orange : .green) { timer.toggle() }
                miniButton("arrow.counterclockwise", "Abbrechen") { timer.reset() }
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 26, height: 36)
            }
            .buttonStyle(.plain)
            .help("Mini-Fenster schließen")
        }
    }
}

// MARK: - Einstellungen

struct SettingsView: View {
    @AppStorage(Prefs.appearance)        private var appearance = AppearanceOption.system.rawValue
    @AppStorage(Prefs.accent)            private var accentRaw = AccentTheme.orange.rawValue
    @AppStorage(Prefs.accentGlow)        private var accentGlow = true
    @AppStorage(Prefs.showMenuBarIcon)   private var showMenuBarIcon = true
    @AppStorage(Prefs.showTimeInMenuBar) private var showTimeInMenuBar = true
    @AppStorage(Prefs.showDockIcon)      private var showDockIcon = true
    @AppStorage(Prefs.minimizeToMenuBar) private var minimizeToMenuBar = true
    @AppStorage(Prefs.showHundredths)    private var showHundredths = true
    @AppStorage(Prefs.miniAboveAll)      private var miniAboveAll = false
    @AppStorage(Prefs.miniStyle)         private var miniStyle = MiniStyle.ring.rawValue
    @AppStorage(Prefs.miniButtonsAlways) private var miniButtonsAlways = false
    @AppStorage(Prefs.timerSound)        private var timerSound = "Glass"
    @AppStorage(Prefs.timerRepeatSound)  private var timerRepeatSound = true

    @State private var automaticUpdates: Bool
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _automaticUpdates = State(initialValue: updater.automaticallyChecksForUpdates)
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Erscheinungsbild") {
                Picker("Darstellung", selection: $appearance) {
                    ForEach(AppearanceOption.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                HStack(spacing: 10) {
                    ForEach(AccentTheme.allCases) { theme in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { accentRaw = theme.rawValue }
                        } label: {
                            Circle()
                                .fill(theme.color)
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                .padding(3)
                                .overlay(Circle().stroke(theme.color, lineWidth: accentRaw == theme.rawValue ? 2.5 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(theme.title)
                        .accessibilityLabel("Akzentfarbe \(theme.title)")
                    }
                    Text(AccentTheme.from(accentRaw).title)
                        .foregroundColor(.secondary)
                }
                Toggle("Farbschimmer hinter dem Glas", isOn: $accentGlow)
            }

            section("Menüleiste und Dock") {
                Toggle("Symbol in der Menüleiste anzeigen", isOn: $showMenuBarIcon)
                Toggle("Laufende Zeit in der Menüleiste anzeigen", isOn: $showTimeInMenuBar)
                    .disabled(!showMenuBarIcon)
                Toggle("Gelber Knopf minimiert in die Menüleiste statt ins Dock",
                       isOn: $minimizeToMenuBar)
                    .disabled(!showMenuBarIcon)
                Toggle("Symbol im Dock anzeigen", isOn: $showDockIcon)
                    .disabled(!showMenuBarIcon)
                Text("Ohne Menüleisten-Symbol bleibt das Dock-Symbol immer sichtbar.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .opacity(showMenuBarIcon ? 0 : 1)
            }

            section("Anzeige") {
                Toggle("Hundertstelsekunden anzeigen (Stoppuhr)", isOn: $showHundredths)
                HStack {
                    Text("Mini-Fenster:")
                    Picker("Mini-Fenster", selection: $miniStyle) {
                        ForEach(MiniStyle.allCases) { s in Text(s.title).tag(s.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }
                Toggle("Knöpfe im Mini-Fenster immer anzeigen (sonst beim Darüberfahren)", isOn: $miniButtonsAlways)
                Toggle("Mini-Fenster auch über Menüleiste und Dock halten", isOn: $miniAboveAll)
            }

            section("Timer") {
                HStack {
                    Picker("Ton", selection: $timerSound) {
                        ForEach(TimerAlarm.sounds, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .frame(width: 200)
                    Button {
                        TimerAlarm.play(timerSound)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    .help("Ton anhören")
                }
                Toggle("Ton wiederholen, bis der Alarm beendet wird (max. 1 Minute)",
                       isOn: $timerRepeatSound)
            }

            section("Updates") {
                Toggle("Automatisch nach Updates suchen", isOn: $automaticUpdates)
                    .onChange(of: automaticUpdates) { newValue in
                        updater.automaticallyChecksForUpdates = newValue
                    }
                HStack {
                    Button("Jetzt nach Updates suchen …") { updater.checkForUpdates() }
                    Spacer()
                    Text("Version \(version)")
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(24)
        .frame(width: 500, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                content()
            }
            .padding(.leading, 4)
        }
    }
}

// MARK: - Timer-Tafel: Modell

enum BoardPalette {
    static let names = ["Rot", "Orange", "Gelb", "Grün", "Blau", "Lila", "Grau"]
    static let colors: [Color] = [
        Color(red: 1.00, green: 0.27, blue: 0.23),
        Color(red: 1.00, green: 0.62, blue: 0.04),
        Color(red: 1.00, green: 0.80, blue: 0.00),
        Color(red: 0.19, green: 0.70, blue: 0.35),
        Color(red: 0.04, green: 0.52, blue: 1.00),
        Color(red: 0.61, green: 0.36, blue: 0.96),
        Color(red: 0.56, green: 0.56, blue: 0.58)
    ]
    /// Symbole zur Auswahl ("" = keins)
    static let icons = ["", "person.2.fill", "book.fill", "pencil", "cup.and.saucer.fill",
                        "figure.walk", "music.note", "lightbulb.fill", "star.fill"]

    static func color(_ index: Int) -> Color { colors[((index % colors.count) + colors.count) % colors.count] }
}

struct BoardTimer: Identifiable, Equatable {
    enum State { case idle, running, paused, finished }

    let id: UUID
    var name: String
    var duration: TimeInterval
    var colorIndex: Int = 4
    var icon: String = ""
    var state: State = .idle
    var endUptime: TimeInterval = 0
    var pausedRemaining: TimeInterval = 0

    var remaining: TimeInterval {
        switch state {
        case .idle:     return duration
        case .running:  return max(0, endUptime - systemUptime)
        case .paused:   return pausedRemaining
        case .finished: return 0
        }
    }

    /// 1 = voll, 0 = abgelaufen
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, remaining / duration))
    }
}

final class BoardModel: ObservableObject {
    static let shared = BoardModel()
    static let maxTimers = 12

    @Published private(set) var timers: [BoardTimer] = []
    private var fireTimer: Timer?

    private struct Saved: Codable {
        var id: UUID
        var name: String
        var duration: TimeInterval
        var colorIndex: Int?
        var icon: String?
    }

    private init() {
        load()
    }

    var hasFinished: Bool { timers.contains { $0.state == .finished } }
    var anyRunning: Bool { timers.contains { $0.state == .running } }
    var anyActive: Bool { timers.contains { $0.state != .idle } }

    /// Der laufende Timer, der als Nächstes abläuft
    var nextRunning: BoardTimer? {
        timers.filter { $0.state == .running }.min { $0.endUptime < $1.endUptime }
    }

    func timer(_ id: UUID) -> BoardTimer? { timers.first { $0.id == id } }
    private func index(_ id: UUID) -> Int? { timers.firstIndex { $0.id == id } }

    // MARK: Bearbeiten

    func add() {
        guard timers.count < BoardModel.maxTimers else { return }
        let duration = timers.last?.duration ?? 600
        // Nächste Farbe, die noch nicht vergeben ist
        let used = Set(timers.map(\.colorIndex))
        let color = (0..<BoardPalette.colors.count).first { !used.contains($0) } ?? timers.count % BoardPalette.colors.count
        timers.append(BoardTimer(id: UUID(), name: "Gruppe \(timers.count + 1)", duration: duration, colorIndex: color))
        save()
    }

    func remove(_ id: UUID) {
        timers.removeAll { $0.id == id }
        save()
        changed()
    }

    func setName(_ id: UUID, _ name: String) {
        guard let i = index(id), timers[i].name != name else { return }
        timers[i].name = name
        save()
    }

    func setColor(_ id: UUID, _ colorIndex: Int) {
        guard let i = index(id) else { return }
        timers[i].colorIndex = colorIndex
        save()
    }

    func setIcon(_ id: UUID, _ icon: String) {
        guard let i = index(id) else { return }
        timers[i].icon = icon
        save()
    }

    func setDuration(_ id: UUID, _ seconds: TimeInterval) {
        guard let i = index(id), timers[i].state == .idle else { return }
        timers[i].duration = max(0, min(seconds, 999 * 60 + 59))
        save()
    }

    // MARK: Steuern

    func toggle(_ id: UUID) {
        guard let i = index(id) else { return }
        switch timers[i].state {
        case .running:          pause(i)
        case .finished:         timers[i].state = .idle
        case .idle, .paused:    start(i)
        }
        changed()
    }

    func reset(_ id: UUID) {
        guard let i = index(id) else { return }
        timers[i].state = .idle
        timers[i].pausedRemaining = 0
        changed()
    }

    func toggleAll() {
        if anyRunning {
            for i in timers.indices where timers[i].state == .running { pause(i) }
        } else {
            for i in timers.indices where timers[i].state == .idle || timers[i].state == .paused { start(i) }
        }
        changed()
    }

    func resetAll() {
        for i in timers.indices {
            timers[i].state = .idle
            timers[i].pausedRemaining = 0
        }
        changed()
    }

    private func start(_ i: Int) {
        let rest = timers[i].state == .paused ? timers[i].pausedRemaining : timers[i].duration
        guard rest > 0 else { return }
        timers[i].endUptime = systemUptime + rest
        timers[i].state = .running
        CountdownTimer.shared.requestNotificationPermission()
    }

    private func pause(_ i: Int) {
        timers[i].pausedRemaining = timers[i].remaining
        timers[i].state = .paused
    }

    private func changed() {
        schedule()
        TimerAlarm.stopIfIdle()
    }

    // Ein einziger Wecker für den Timer, der als Nächstes abläuft
    private func schedule() {
        fireTimer?.invalidate()
        fireTimer = nil
        guard let next = nextRunning else { return }
        let timer = Timer(timeInterval: max(0.01, next.endUptime - systemUptime), repeats: false) { [weak self] _ in
            self?.checkFinished()
        }
        RunLoop.main.add(timer, forMode: .common)
        fireTimer = timer
    }

    private func checkFinished() {
        let now = systemUptime
        for i in timers.indices where timers[i].state == .running && timers[i].endUptime - now <= 0.05 {
            timers[i].state = .finished
            let name = timers[i].name.trimmingCharacters(in: .whitespaces)
            TimerAlarm.start(
                title: name.isEmpty ? "Timer abgelaufen" : "\(name): Zeit ist um",
                body: "Die eingestellte Zeit (\(formatCountdown(timers[i].duration))) ist um."
            )
        }
        schedule()
    }

    // MARK: Speichern (Namen, Dauern, Farben, Symbole; laufende Timer starten nach dem Neustart bei null)

    private func save() {
        let saved = timers.map {
            Saved(id: $0.id, name: $0.name, duration: $0.duration, colorIndex: $0.colorIndex, icon: $0.icon)
        }
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Prefs.board)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Prefs.board),
           let saved = try? JSONDecoder().decode([Saved].self, from: data),
           !saved.isEmpty {
            timers = saved.enumerated().map { n, s in
                BoardTimer(id: s.id, name: s.name, duration: s.duration,
                           colorIndex: s.colorIndex ?? (n == 0 ? 0 : 4), icon: s.icon ?? "person.2.fill")
            }
        } else {
            timers = [
                BoardTimer(id: UUID(), name: "Gruppe 1", duration: 600, colorIndex: 0, icon: "person.2.fill"),
                BoardTimer(id: UUID(), name: "Gruppe 2", duration: 600, colorIndex: 4, icon: "person.2.fill")
            ]
        }
    }
}

// MARK: - Timer-Tafel: Ansicht

enum BoardLayout {
    /// Spaltenzahl, bei der die Karten möglichst groß werden
    static func columns(count: Int, in size: CGSize) -> Int {
        let n = max(1, count)
        var best = 1
        var bestScore: CGFloat = 0
        for c in 1...n {
            let rows = (n + c - 1) / c
            let w = size.width / CGFloat(c)
            let h = size.height / CGFloat(rows)
            let score = min(w / 1.45, h)
            if score > bestScore + 0.5 {
                bestScore = score
                best = c
            }
        }
        return best
    }
}

struct BoardView: View {
    @ObservedObject private var board = BoardModel.shared
    private let spacing: CGFloat = 14

    var body: some View {
        VStack(spacing: 14) {
            toolbar

            GeometryReader { geo in
                let count = board.timers.count
                let cols = BoardLayout.columns(count: count, in: geo.size)
                let rows = max(1, (count + cols - 1) / cols)

                if count == 0 {
                    Text("Noch keine Timer. Klicke auf „+ Timer“.")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: spacing) {
                        ForEach(0..<rows, id: \.self) { r in
                            HStack(spacing: spacing) {
                                ForEach(0..<cols, id: \.self) { c in
                                    let i = r * cols + c
                                    if i < count {
                                        BoardCard(timer: board.timers[i])
                                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                                    } else {
                                        Color.clear
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: board.timers.count)
        .background(AccentGlow())
        .frame(minWidth: 480, idealWidth: 1000, maxWidth: .infinity,
               minHeight: 360, idealHeight: 640, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { board.add() } label: {
                Label("Timer", systemImage: "plus")
            }
            .disabled(board.timers.count >= BoardModel.maxTimers)
            .keyboardShortcut("n", modifiers: .command)
            .help("Neuen Timer hinzufügen (⌘N)")

            Button { board.toggleAll() } label: {
                Label(board.anyRunning ? "Alle pausieren" : "Alle starten",
                      systemImage: board.anyRunning ? "pause.fill" : "play.fill")
            }
            .disabled(board.timers.isEmpty)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Alle Timer starten bzw. pausieren (⌘↩)")

            Button { board.resetAll() } label: {
                Label("Alle zurücksetzen", systemImage: "arrow.counterclockwise")
            }
            .disabled(!board.anyActive)

            Button { AppDelegate.shared.toggleBoardFullScreen() } label: {
                Label("Vollbild", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .keyboardShortcut("f", modifiers: [.command, .control])
            .help("Vollbild ein/aus (⌃⌘F)")
        }
        .controlSize(.large)
        .glassButtons()
    }
}

struct PillButtonStyle: ButtonStyle {
    let color: Color
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: .semibold))
            .lineLimit(1)
            .foregroundColor(color)
            .padding(.horizontal, size * 1.2)
            .padding(.vertical, size * 0.45)
            .glassSurface(in: Capsule(), tint: color.opacity(configuration.isPressed ? 0.34 : 0.18))
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// Auswahl von Farbe und Symbol für einen Tafel-Timer
struct BoardStylePicker: View {
    let timer: BoardTimer
    @ObservedObject private var board = BoardModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Farbe")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 8) {
                ForEach(BoardPalette.colors.indices, id: \.self) { i in
                    Button { board.setColor(timer.id, i) } label: {
                        Circle()
                            .fill(BoardPalette.colors[i])
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .padding(2)
                            .overlay(Circle().stroke(BoardPalette.colors[i],
                                                     lineWidth: (board.timer(timer.id)?.colorIndex ?? -1) == i ? 2.5 : 0))
                    }
                    .buttonStyle(.plain)
                    .help(BoardPalette.names[i])
                }
            }
            Text("Symbol")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 6) {
                ForEach(BoardPalette.icons, id: \.self) { icon in
                    Button { board.setIcon(timer.id, icon) } label: {
                        Group {
                            if icon.isEmpty {
                                Image(systemName: "nosign")
                            } else {
                                Image(systemName: icon)
                            }
                        }
                        .font(.system(size: 13))
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color.primary.opacity((board.timer(timer.id)?.icon ?? "") == icon ? 0.16 : 0.05))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(icon.isEmpty ? "Kein Symbol" : "Symbol")
                }
            }
        }
        .padding(14)
    }
}

struct BoardCard: View {
    let timer: BoardTimer
    @ObservedObject private var board = BoardModel.shared
    @State private var showStyle = false

    private var current: BoardTimer { board.timer(timer.id) ?? timer }
    private var tint: Color { BoardPalette.color(timer.colorIndex) }

    private var nameBinding: Binding<String> {
        Binding(get: { current.name }, set: { board.setName(timer.id, $0) })
    }
    private var minutesBinding: Binding<Int> {
        Binding(get: { Int(current.duration) / 60 },
                set: { board.setDuration(timer.id, TimeInterval(max(0, $0) * 60 + Int(current.duration) % 60)) })
    }
    private var secondsBinding: Binding<Int> {
        Binding(get: { Int(current.duration) % 60 },
                set: { board.setDuration(timer.id, TimeInterval((Int(current.duration) / 60) * 60 + max(0, min(59, $0)))) })
    }

    private var mainTitle: String {
        switch timer.state {
        case .idle:     return "Start"
        case .running:  return "Pause"
        case .paused:   return "Weiter"
        case .finished: return "OK"
        }
    }
    private var mainColor: Color {
        switch timer.state {
        case .idle, .paused: return .green
        case .running:       return .orange
        case .finished:      return .red
        }
    }
    private var statusText: String {
        switch timer.state {
        case .idle:     return "bereit"
        case .running:  return "läuft"
        case .paused:   return "pausiert"
        case .finished: return "Zeit ist um!"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let timeSize = max(20, min(w * 0.22, h * 0.30))
            let labelSize = max(13, min(w * 0.06, h * 0.09))
            let small = max(11, min(w * 0.032, h * 0.052))

            TimelineView(.animation(minimumInterval: 1.0 / 20,
                                    paused: timer.state != .running && timer.state != .finished)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let blink = timer.state == .finished && Int(t * 2) % 2 == 0
                ZStack {
                    // Füllstand: die Farbe läuft mit der Zeit nach unten ab
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        LinearGradient(colors: [tint.opacity(0.06), tint.opacity(0.30), tint.opacity(0.40)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: h * CGFloat(timer.progress))
                    }
                    .frame(width: w, height: h)

                    VStack(spacing: h * 0.03) {
                        HStack(spacing: 8) {
                            Button { showStyle.toggle() } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(tint).frame(width: labelSize * 0.55, height: labelSize * 0.55)
                                    if !timer.icon.isEmpty {
                                        Image(systemName: timer.icon)
                                            .font(.system(size: labelSize * 0.75, weight: .semibold))
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Farbe und Symbol wählen")
                            .popover(isPresented: $showStyle, arrowEdge: .bottom) {
                                BoardStylePicker(timer: timer)
                            }

                            TextField("Beschriftung …", text: nameBinding)
                                .textFieldStyle(.plain)
                                .font(.system(size: labelSize, weight: .bold))
                                .fixedSize()
                        }
                        .padding(.horizontal, w * 0.06)

                        Text(formatCountdown(timer.remaining))
                            .font(.system(size: timeSize, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundColor(timer.state == .finished ? .red : .primary)
                            .opacity(blink ? 0.35 : 1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                            .rollingDigits(Int(timer.remaining.rounded(.up)), down: true)

                        Text(statusText)
                            .font(.system(size: small, weight: .semibold))
                            .foregroundColor(timer.state == .finished ? .red : .secondary)

                        if timer.state == .idle {
                            HStack(spacing: 6) {
                                TextField("", value: minutesBinding, format: .number)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: small * 4)
                                Text("Min.")
                                TextField("", value: secondsBinding, format: .number)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: small * 3.2)
                                Text("Sek.")
                                Menu("Schnellwahl") {
                                    ForEach(CountdownTimer.presetMinutes, id: \.self) { m in
                                        Button("\(m) Min.") { board.setDuration(timer.id, TimeInterval(m * 60)) }
                                    }
                                }
                                .fixedSize()
                            }
                            .font(.system(size: small))
                            .foregroundColor(.secondary)
                        }

                        HStack(spacing: 10) {
                            Button(mainTitle) {
                                Haptics.tap()
                                board.toggle(timer.id)
                            }
                            .buttonStyle(PillButtonStyle(color: mainColor, size: small * 1.15))
                            .disabled(timer.state == .idle && timer.duration == 0)
                            Button("Zurücksetzen") { board.reset(timer.id) }
                                .buttonStyle(PillButtonStyle(color: .gray, size: small * 1.15))
                                .disabled(timer.state == .idle)
                                .opacity(timer.state == .idle ? 0.45 : 1)
                        }
                    }
                    .padding(.vertical, h * 0.04)
                }
                .frame(width: w, height: h)
                .clipShape(shape)
                .animation(.easeInOut(duration: 0.5), value: timer.colorIndex)
            }
        }
        .glassSurface(in: shape, tint: timer.state == .finished ? Color.red.opacity(0.20) : nil)
        .overlay(shape.strokeBorder(borderColor, lineWidth: 2.5))
        .overlay(alignment: .topTrailing) {
            Button { confirmRemove() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(12)
            }
            .buttonStyle(.plain)
            .help("Timer entfernen")
        }
        .simultaneousGesture(TapGesture().onEnded {
            // Klick irgendwo auf die blinkende Karte beendet den Alarm
            if timer.state == .finished { board.reset(timer.id) }
        })
    }

    private var borderColor: Color {
        switch timer.state {
        case .idle:     return .clear
        case .running:  return tint.opacity(0.55)
        case .paused:   return Color.gray.opacity(0.45)
        case .finished: return .red
        }
    }

    private func confirmRemove() {
        if timer.state == .running {
            let alert = NSAlert()
            let name = timer.name.isEmpty ? "Timer" : timer.name
            alert.messageText = "„\(name)“ läuft noch."
            alert.informativeText = "Soll der Timer trotzdem entfernt werden?"
            alert.addButton(withTitle: "Entfernen")
            alert.addButton(withTitle: "Abbrechen")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        board.remove(timer.id)
    }
}
