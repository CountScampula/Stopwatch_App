// Stoppuhr – eine kleine native Stoppuhr für macOS (ab macOS 12)
// Bauen:  ./build.sh   (erzeugt Stoppuhr.app, lädt Sparkle beim ersten Mal herunter)
// Auto-Update über Sparkle, Updates kommen aus den GitHub-Releases.
//
// Tasten im Hauptfenster:
//   Leertaste = Start/Stopp   L = Runde   R = Zurücksetzen   M = Mini-Fenster ein/aus
//   ⌘, = Einstellungen        ⌘1 = Stoppuhr-Fenster
//
// Menüleiste: Linksklick öffnet die Stoppuhr als Popover, Rechtsklick ein Menü.

import SwiftUI
import AppKit
import Combine
import Sparkle

// MARK: - Einstellungen

enum Prefs {
    static let showMenuBarIcon   = "showMenuBarIcon"
    static let showTimeInMenuBar = "showTimeInMenuBar"
    static let showDockIcon      = "showDockIcon"
    static let minimizeToMenuBar = "minimizeToMenuBar"
    static let showHundredths    = "showHundredths"
    static let miniAboveAll      = "miniAboveAll"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showMenuBarIcon: true,
            showTimeInMenuBar: true,
            showDockIcon: true,
            minimizeToMenuBar: true,
            showHundredths: true,
            miniAboveAll: false
        ])
    }

    static func bool(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }
}

// Zustand, den mehrere Fenster anzeigen
final class AppState: ObservableObject {
    static let shared = AppState()
    @Published var miniVisible = false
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
                Button("Stoppuhr-Fenster") { appDelegate.showMainWindow() }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Mini-Fenster ein/aus") { appDelegate.toggleMini() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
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
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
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
        sw.objectWillChange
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

    // MARK: Hauptfenster

    private func createMainWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Stoppuhr"
        window.contentViewController = NSHostingController(rootView: ContentView())
        window.setContentSize(NSSize(width: 340, height: 540))
        window.minSize = NSSize(width: 320, height: 460)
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
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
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

        let symbol = sw.isRunning ? "stopwatch.fill" : "stopwatch"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stoppuhr")
        image?.isTemplate = true
        button.image = image

        let showTime = Prefs.bool(Prefs.showTimeInMenuBar)
        let hasTime = sw.isRunning || sw.accumulated > 0
        if showTime && hasTime {
            button.attributedTitle = NSAttributedString(
                string: " " + formatTime(sw.elapsed, hundredths: false),
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize,
                                                                    weight: .regular)]
            )
        } else {
            button.title = ""
        }

        if showTime && sw.isRunning { startStatusTimer() } else { stopStatusTimer() }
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

        func add(_ title: String, _ action: Selector, enabled: Bool = true, state: Bool = false) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            entry.state = state ? .on : .off
            menu.addItem(entry)
        }

        add(sw.isRunning ? "Stopp" : "Start", #selector(menuToggle))
        add("Runde", #selector(menuLap), enabled: sw.isRunning)
        add("Zurücksetzen", #selector(menuReset), enabled: !sw.isRunning && sw.accumulated > 0)
        menu.addItem(.separator())
        add("Stoppuhr-Fenster anzeigen", #selector(showMainWindow))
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

// MARK: - Modell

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

    // Monotone Systemuhr – unabhängig von Zeitumstellungen
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var elapsed: TimeInterval {
        if let start = startUptime {
            return accumulated + (uptime - start)
        }
        return accumulated
    }

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        guard !isRunning else { return }
        startUptime = uptime
        isRunning = true
    }

    func stop() {
        guard isRunning, let start = startUptime else { return }
        accumulated += uptime - start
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

// MARK: - Gemeinsame Bausteine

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

struct LapList: View {
    @ObservedObject var sw: Stopwatch
    @AppStorage(Prefs.showHundredths) private var showHundredths = true

    var body: some View {
        List(sw.laps) { lap in
            HStack {
                Text("Runde \(lap.number)")
                Spacer()
                Text(formatTime(lap.split, hundredths: showHundredths))
                    .font(.body.monospacedDigit())
            }
            .foregroundStyle(color(for: lap))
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
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(
                Circle().fill(color.opacity(configuration.isPressed ? 0.35 : 0.18))
            )
            .contentShape(Circle())
    }
}

// MARK: - Hauptfenster

struct ContentView: View {
    @ObservedObject private var sw = Stopwatch.shared
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 24) {
            TimeDisplay(sw: sw, size: 60)
                .padding(.top, 28)
                .padding(.horizontal)

            ControlButtons(sw: sw)

            Button {
                AppDelegate.shared.toggleMini()
            } label: {
                Label(state.miniVisible ? "Mini-Fenster ausblenden" : "Mini-Fenster (schwebend)",
                      systemImage: "pip")
            }

            if sw.laps.isEmpty {
                Spacer()
                Text("Leertaste: Start/Stopp · L: Runde · R: Zurücksetzen · M: Mini-Fenster")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.bottom, 16)
            } else {
                LapList(sw: sw)
            }
        }
        .frame(minWidth: 320, idealWidth: 340, minHeight: 460, idealHeight: 540)
        .background(shortcutButtons)
    }

    // Unsichtbare Knöpfe, damit L, R und M als Tastenkürzel funktionieren
    private var shortcutButtons: some View {
        ZStack {
            Button("Runde") { sw.lap() }
                .keyboardShortcut("l", modifiers: [])
            Button("Zurücksetzen") { if !sw.isRunning { sw.reset() } }
                .keyboardShortcut("r", modifiers: [])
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
    static let width: CGFloat = 290
    static let height: CGFloat = 380

    @ObservedObject private var sw = Stopwatch.shared
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 14) {
            TimeDisplay(sw: sw, size: 42)
                .padding(.top, 6)

            ControlButtons(sw: sw, size: 72, spacing: 32)

            Group {
                if sw.laps.isEmpty {
                    VStack {
                        Spacer()
                        Text("Noch keine Runden")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                } else {
                    LapList(sw: sw)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            HStack(spacing: 14) {
                Button { AppDelegate.shared.showMainWindow() } label: {
                    Image(systemName: "macwindow")
                }
                .help("Stoppuhr-Fenster anzeigen")

                Button { AppDelegate.shared.toggleMini() } label: {
                    Image(systemName: state.miniVisible ? "pip.fill" : "pip")
                }
                .help(state.miniVisible ? "Mini-Fenster ausblenden" : "Mini-Fenster anzeigen")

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
    @ObservedObject private var sw = Stopwatch.shared
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TimeDisplay(sw: sw, size: 28, weight: .medium)
                .frame(minWidth: 160, alignment: .leading)

            Button { sw.toggle() } label: {
                Image(systemName: sw.isRunning ? "pause.fill" : "play.fill")
                    .foregroundStyle(sw.isRunning ? Color.red : Color.green)
            }
            .help(sw.isRunning ? "Stopp" : "Start")

            Button { sw.isRunning ? sw.lap() : sw.reset() } label: {
                Image(systemName: sw.isRunning ? "flag.fill" : "arrow.counterclockwise")
            }
            .help(sw.isRunning ? "Runde" : "Zurücksetzen")
            .disabled(!sw.isRunning && sw.accumulated == 0)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .help("Mini-Fenster schließen")
        }
        .font(.system(size: 17))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fixedSize()
    }
}

// MARK: - Einstellungen

struct SettingsView: View {
    @AppStorage(Prefs.showMenuBarIcon)   private var showMenuBarIcon = true
    @AppStorage(Prefs.showTimeInMenuBar) private var showTimeInMenuBar = true
    @AppStorage(Prefs.showDockIcon)      private var showDockIcon = true
    @AppStorage(Prefs.minimizeToMenuBar) private var minimizeToMenuBar = true
    @AppStorage(Prefs.showHundredths)    private var showHundredths = true
    @AppStorage(Prefs.miniAboveAll)      private var miniAboveAll = false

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
            section("Menüleiste und Dock") {
                Toggle("Symbol in der Menüleiste anzeigen", isOn: $showMenuBarIcon)
                Toggle("Laufende Zeit in der Menüleiste anzeigen", isOn: $showTimeInMenuBar)
                    .disabled(!showMenuBarIcon)
                Toggle("Gelber Knopf minimiert in die Menüleiste statt ins Dock",
                       isOn: $minimizeToMenuBar)
                    .disabled(!showMenuBarIcon)
                Toggle("Symbol im Dock anzeigen", isOn: $showDockIcon)
                    .disabled(!showMenuBarIcon)
                if !showMenuBarIcon {
                    Text("Ohne Menüleisten-Symbol bleibt das Dock-Symbol immer sichtbar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            section("Anzeige") {
                Toggle("Hundertstelsekunden anzeigen", isOn: $showHundredths)
                Toggle("Mini-Fenster auch über Menüleiste und Dock halten", isOn: $miniAboveAll)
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
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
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
