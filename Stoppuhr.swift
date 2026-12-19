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
    static let board             = "boardTimers"       // Timer-Tafel (Namen und Dauern)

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
            timerRepeatSound: true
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
        let window = AppDelegate.makeGlassWindow(ContentView(), size: NSSize(width: 340, height: 560))
        window.title = "Stoppuhr"
        window.minSize = NSSize(width: 320, height: 500)
        window.isReleasedWhenClosed = false

        let autosaveName = "StoppuhrHauptfenster"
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
            let size = host.fittingSize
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

        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stoppuhr")
        image?.isTemplate = true
        button.image = image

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

    private var endUptime: TimeInterval?
    private var pausedRemaining: TimeInterval = 0
    private var fireTimer: Timer?
    private var askedForNotifications = false

    private init() {
        Prefs.registerDefaults()
        duration = max(0, UserDefaults.standard.double(forKey: Prefs.timerDuration))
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

struct TimeDisplay: View {
    @ObservedObject var sw: Stopwatch
    var size: CGFloat
    var weight: Font.Weight = .light
    @AppStorage(Prefs.showHundredths) private var showHundredths = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.01, paused: !sw.isRunning)) { _ in
            Text(formatTime(sw.elapsed, hundredths: showHundredths))
                .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

struct CountdownDisplay: View {
    @ObservedObject var timer: CountdownTimer
    var size: CGFloat
    var weight: Font.Weight = .light

    var body: some View {
        let animating = timer.state == .running || timer.state == .finished
        TimelineView(.animation(minimumInterval: 0.05, paused: !animating)) { context in
            let blinkOff = timer.state == .finished
                && Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Text(formatCountdown(timer.remaining))
                .font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
                .foregroundColor(timer.state == .finished ? .red : .primary)
                .opacity(blinkOff ? 0.3 : 1)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

struct CountdownRing: View {
    @ObservedObject var timer: CountdownTimer
    var diameter: CGFloat
    var fontSize: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.18), lineWidth: diameter * 0.045)
            TimelineView(.animation(minimumInterval: 0.05, paused: timer.state != .running)) { _ in
                Circle()
                    .trim(from: 0, to: timer.progress)
                    .stroke(Color.orange,
                            style: StrokeStyle(lineWidth: diameter * 0.045, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 4) {
                CountdownDisplay(timer: timer, size: fontSize)
                Text(timer.state == .finished ? "Zeit ist um!" : "von \(formatCountdown(timer.duration))")
                    .font(.system(size: fontSize * 0.3))
                    .foregroundColor(timer.state == .finished ? .red : .secondary)
            }
            .padding(diameter * 0.1)
        }
        .frame(width: diameter, height: diameter)
    }
}

struct DurationPicker: View {
    @ObservedObject var timer: CountdownTimer
    var compact: Bool = false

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
        VStack(spacing: compact ? 8 : 12) {
            HStack(spacing: 4) {
                unit(hours, range: 0..<24, label: "Std.")
                unit(minutes, range: 0..<60, label: "Min.")
                unit(seconds, range: 0..<60, label: "Sek.")
            }

            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(CountdownTimer.presetMinutes, id: \.self) { m in
                    Button("\(m) Min.") { timer.duration = TimeInterval(m * 60) }
                        .controlSize(compact ? .small : .regular)
                }
            }
        }
    }

    private func unit(_ value: Binding<Int>, range: Range<Int>, label: String) -> some View {
        HStack(spacing: 2) {
            Picker(label, selection: value) {
                ForEach(range, id: \.self) { n in
                    Text(String(format: "%02d", n)).tag(n)
                }
            }
            .labelsHidden()
            .frame(width: compact ? 58 : 64)
            Text(label)
                .font(compact ? .caption : .callout)
                .foregroundColor(.secondary)
        }
    }
}

struct ControlButtons: View {
    @ObservedObject var sw: Stopwatch
    var size: CGFloat = 96
    var spacing: CGFloat = 48

    var body: some View {
        HStack(spacing: spacing) {
            Button(sw.isRunning ? "Runde" : "Zurücksetzen") {
                sw.isRunning ? sw.lap() : sw.reset()
            }
            .buttonStyle(RoundButtonStyle(color: .gray, size: size))
            .disabled(!sw.isRunning && sw.accumulated == 0)
            .opacity(!sw.isRunning && sw.accumulated == 0 ? 0.4 : 1)

            Button(sw.isRunning ? "Stopp" : "Start") {
                sw.toggle()
            }
            .buttonStyle(RoundButtonStyle(color: sw.isRunning ? .red : .green, size: size))
            .keyboardShortcut(.space, modifiers: [])
        }
    }
}

struct TimerButtons: View {
    @ObservedObject var timer: CountdownTimer
    var size: CGFloat = 96
    var spacing: CGFloat = 48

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

    var body: some View {
        HStack(spacing: spacing) {
            Button("Abbrechen") { timer.reset() }
                .buttonStyle(RoundButtonStyle(color: .gray, size: size))
                .disabled(timer.state == .idle)
                .opacity(timer.state == .idle ? 0.4 : 1)

            Button(mainTitle) { timer.toggle() }
                .buttonStyle(RoundButtonStyle(color: mainColor, size: size))
                .disabled(timer.state == .idle && timer.duration == 0)
                .keyboardShortcut(.space, modifiers: [])
        }
    }
}

struct LapList: View {
    @ObservedObject var sw: Stopwatch
    @AppStorage(Prefs.showHundredths) private var showHundredths = true

    var body: some View {
        let list = List(sw.laps) { lap in
            HStack {
                Text("Runde \(lap.number)")
                Spacer()
                Text(formatTime(lap.split, hundredths: showHundredths))
                    .font(.body.monospacedDigit())
            }
            .foregroundColor(color(for: lap))
        }
        if #available(macOS 13.0, *) {
            list
                .scrollContentBackground(.hidden)
                .padding(.vertical, 4)
                .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
        } else {
            list
        }
    }

    // Schnellste Runde grün, langsamste rot (ab 2 Runden)
    private func color(for lap: Lap) -> Color {
        guard sw.laps.count >= 2 else { return .primary }
        let splits = sw.laps.map(\.split)
        if lap.split == splits.min() { return .green }
        if lap.split == splits.max() { return .red }
        return .primary
    }
}

struct RoundButtonStyle: ButtonStyle {
    let color: Color
    var size: CGFloat = 96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.145, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .foregroundColor(color)
            .frame(width: size, height: size)
            .glassSurface(in: Circle(), tint: color.opacity(configuration.isPressed ? 0.36 : 0.20))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Circle())
    }
}

// MARK: - Inhalte der beiden Modi

struct StopwatchPanel: View {
    @ObservedObject private var sw = Stopwatch.shared
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 14 : 24) {
            TimeDisplay(sw: sw, size: compact ? 42 : 60)
                .padding(.horizontal)

            ControlButtons(sw: sw, size: compact ? 72 : 96, spacing: compact ? 32 : 48)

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
                LapList(sw: sw)
            }
        }
    }
}

struct TimerPanel: View {
    @ObservedObject private var timer = CountdownTimer.shared
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 12 : 20) {
            if timer.state == .idle {
                CountdownDisplay(timer: timer, size: compact ? 42 : 60)
                    .padding(.horizontal)
                DurationPicker(timer: timer, compact: compact)
                    .padding(.horizontal, compact ? 0 : 16)
            } else {
                CountdownRing(timer: timer,
                              diameter: compact ? 170 : 230,
                              fontSize: compact ? 34 : 46)
            }

            TimerButtons(timer: timer, size: compact ? 72 : 96, spacing: compact ? 32 : 48)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Hauptfenster

struct ContentView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 20) {
            ModePicker()
                .padding(.horizontal, 50)
                .padding(.top, 16)

            Group {
                switch state.mode {
                case .stopwatch: StopwatchPanel()
                case .timer:     TimerPanel()
                }
            }
            .frame(maxHeight: .infinity)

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
        .frame(minWidth: 320, idealWidth: 340, minHeight: 500, idealHeight: 560)
        .background(shortcutButtons)
    }

    // Unsichtbare Knöpfe, damit L, R, T und M als Tastenkürzel funktionieren
    private var shortcutButtons: some View {
        ZStack {
            Button("Runde") {
                if state.mode == .stopwatch { Stopwatch.shared.lap() }
            }
            .keyboardShortcut("l", modifiers: [])

            Button("Zurücksetzen") {
                switch state.mode {
                case .stopwatch:
                    if !Stopwatch.shared.isRunning { Stopwatch.shared.reset() }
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
    static let width: CGFloat = 300
    static let height: CGFloat = 440

    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 14) {
            ModePicker()
                .padding(.horizontal, 30)

            Group {
                switch state.mode {
                case .stopwatch: StopwatchPanel(compact: true)
                case .timer:     TimerPanel(compact: true)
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
        .frame(width: PopoverView.width, height: PopoverView.height)
    }
}

// MARK: - Mini-Fenster

struct MiniView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var sw = Stopwatch.shared
    @ObservedObject private var timer = CountdownTimer.shared
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state.mode == .timer ? "timer" : "stopwatch")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .help("Klicken zum Wechseln zwischen Stoppuhr und Timer")
                .onTapGesture { state.toggleMode() }

            Group {
                switch state.mode {
                case .stopwatch:
                    TimeDisplay(sw: sw, size: 28, weight: .medium)
                case .timer:
                    CountdownDisplay(timer: timer, size: 28, weight: .medium)
                }
            }
            .frame(minWidth: 160, alignment: .leading)

            switch state.mode {
            case .stopwatch:
                Button { sw.toggle() } label: {
                    Image(systemName: sw.isRunning ? "pause.fill" : "play.fill")
                        .foregroundColor(sw.isRunning ? .red : .green)
                }
                .help(sw.isRunning ? "Stopp" : "Start")

                Button { sw.isRunning ? sw.lap() : sw.reset() } label: {
                    Image(systemName: sw.isRunning ? "flag.fill" : "arrow.counterclockwise")
                }
                .help(sw.isRunning ? "Runde" : "Zurücksetzen")
                .disabled(!sw.isRunning && sw.accumulated == 0)

            case .timer:
                Button { timer.toggle() } label: {
                    Image(systemName: timerIcon)
                        .foregroundColor(timer.state == .running ? .orange
                                         : timer.state == .finished ? .red : .green)
                }
                .help(timer.state == .running ? "Pause" : timer.state == .finished ? "Alarm beenden" : "Start")
                .disabled(timer.state == .idle && timer.duration == 0)

                Button { timer.reset() } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .help("Abbrechen")
                .disabled(timer.state == .idle)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .help("Mini-Fenster schließen")
        }
        .font(.system(size: 17))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(10)          // Platz für den Schatten des Glases
        .fixedSize()
    }

    private var timerIcon: String {
        switch timer.state {
        case .running:  return "pause.fill"
        case .finished: return "checkmark"
        default:        return "play.fill"
        }
    }
}

// MARK: - Einstellungen

struct SettingsView: View {
    @AppStorage(Prefs.appearance)        private var appearance = AppearanceOption.system.rawValue
    @AppStorage(Prefs.showMenuBarIcon)   private var showMenuBarIcon = true
    @AppStorage(Prefs.showTimeInMenuBar) private var showTimeInMenuBar = true
    @AppStorage(Prefs.showDockIcon)      private var showDockIcon = true
    @AppStorage(Prefs.minimizeToMenuBar) private var minimizeToMenuBar = true
    @AppStorage(Prefs.showHundredths)    private var showHundredths = true
    @AppStorage(Prefs.miniAboveAll)      private var miniAboveAll = false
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
                Text("„System“ folgt der Einstellung von macOS.")
                    .font(.caption)
                    .foregroundColor(.secondary)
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
        .frame(width: 480, alignment: .leading)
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

struct BoardTimer: Identifiable, Equatable {
    enum State { case idle, running, paused, finished }

    let id: UUID
    var name: String
    var duration: TimeInterval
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
        timers.append(BoardTimer(id: UUID(), name: "Gruppe \(timers.count + 1)", duration: duration))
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

    // MARK: Speichern (Namen und Dauern; laufende Timer starten nach dem Neustart wieder bei null)

    private func save() {
        let saved = timers.map { Saved(id: $0.id, name: $0.name, duration: $0.duration) }
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Prefs.board)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Prefs.board),
           let saved = try? JSONDecoder().decode([Saved].self, from: data),
           !saved.isEmpty {
            timers = saved.map { BoardTimer(id: $0.id, name: $0.name, duration: $0.duration) }
        } else {
            timers = [
                BoardTimer(id: UUID(), name: "Gruppe 1", duration: 600),
                BoardTimer(id: UUID(), name: "Gruppe 2", duration: 600)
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
    private let spacing: CGFloat = 12

    var body: some View {
        VStack(spacing: 12) {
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
        .padding(14)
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
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

struct BoardCard: View {
    let timer: BoardTimer
    @ObservedObject private var board = BoardModel.shared

    private var current: BoardTimer { board.timer(timer.id) ?? timer }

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
    private var borderColor: Color {
        switch timer.state {
        case .idle:     return .clear
        case .running:  return Color.orange.opacity(0.55)
        case .paused:   return Color.gray.opacity(0.45)
        case .finished: return .red
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let timeSize = max(20, min(w * 0.22, h * 0.32))
            let labelSize = max(13, min(w * 0.065, h * 0.1))
            let small = max(11, min(w * 0.032, h * 0.055))

            VStack(spacing: h * 0.035) {
                TextField("Beschriftung …", text: nameBinding)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: labelSize, weight: .bold))
                    .padding(.horizontal, w * 0.08)

                TimelineView(.animation(minimumInterval: 0.1,
                                        paused: timer.state != .running && timer.state != .finished)) { context in
                    let blinkOff = timer.state == .finished
                        && Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                    VStack(spacing: h * 0.035) {
                        Text(formatCountdown(timer.remaining))
                            .font(.system(size: timeSize, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundColor(timer.state == .finished ? .red : .primary)
                            .opacity(blinkOff ? 0.35 : 1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)

                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.18))
                            Capsule().fill(Color.orange)
                                .frame(width: w * 0.78 * timer.progress)
                        }
                        .frame(width: w * 0.78, height: max(4, h * 0.016))
                    }
                }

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
                    Button(mainTitle) { board.toggle(timer.id) }
                        .buttonStyle(PillButtonStyle(color: mainColor, size: small * 1.15))
                        .disabled(timer.state == .idle && timer.duration == 0)
                    Button("Zurücksetzen") { board.reset(timer.id) }
                        .buttonStyle(PillButtonStyle(color: .gray, size: small * 1.15))
                        .disabled(timer.state == .idle)
                        .opacity(timer.state == .idle ? 0.45 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, h * 0.04)
        }
        .glassSurface(in: RoundedRectangle(cornerRadius: 26, style: .continuous),
                      tint: timer.state == .finished ? Color.red.opacity(0.22) : nil)
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 2.5)
        )
        .overlay(alignment: .topTrailing) {
            Button { confirmRemove() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(10)
            }
            .buttonStyle(.plain)
            .help("Timer entfernen")
        }
        .simultaneousGesture(TapGesture().onEnded {
            // Klick irgendwo auf die blinkende Karte beendet den Alarm
            if timer.state == .finished { board.reset(timer.id) }
        })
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
