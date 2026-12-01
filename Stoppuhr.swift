// Stoppuhr – eine kleine native Stoppuhr für macOS (ab macOS 12)
// Bauen:  ./build.sh   (erzeugt Stoppuhr.app, lädt Sparkle beim ersten Mal herunter)
// Auto-Update über Sparkle, Updates kommen aus den GitHub-Releases.
//
// Tasten im Hauptfenster:
//   Leertaste = Start/Stopp   L = Runde   R = Zurücksetzen   M = Mini-Fenster ein/aus
//
// Das Mini-Fenster schwebt über allen Fenstern, ist auf allen Schreibtischen
// und über Vollbild-Apps sichtbar und lässt sich mit der Maus verschieben.

import SwiftUI
import AppKit
import Combine
import Sparkle

// MARK: - App

@main
struct StoppuhrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("Stoppuhr") {
            ContentView()
                .frame(minWidth: 320, idealWidth: 340, minHeight: 460, idealHeight: 540)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: appDelegate.updaterController.updater)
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
    @State private var automaticChecks: Bool
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        self.viewModel = CheckForUpdatesViewModel(updater: updater)
        _automaticChecks = State(initialValue: updater.automaticallyChecksForUpdates)
    }

    var body: some View {
        Button("Nach Updates suchen …") {
            updater.checkForUpdates()
        }
        .disabled(!viewModel.canCheckForUpdates)

        Toggle("Automatisch nach Updates suchen", isOn: $automaticChecks)
            .onChange(of: automaticChecks) { newValue in
                updater.automaticallyChecksForUpdates = newValue
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate?

    // Startet die automatische Update-Prüfung (Einstellungen in Info.plist)
    let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    private var miniPanel: FloatingPanel?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nötig, wenn das Programm ohne .app-Bundle aus dem Terminal gestartet wird
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // App läuft weiter, wenn das Hauptfenster zu ist – das Mini-Fenster bleibt.
    // Beenden mit ⌘Q, Hauptfenster zurück per Klick aufs Dock-Symbol.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    var isMiniVisible: Bool { miniPanel?.isVisible ?? false }

    func toggleMini() {
        isMiniVisible ? hideMini() : showMini()
    }

    func showMini() {
        if miniPanel == nil {
            let host = DraggableHostingView(
                rootView: MiniView(sw: .shared, onClose: { [weak self] in self?.hideMini() })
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
        miniPanel?.orderFrontRegardless()
        Stopwatch.shared.objectWillChange.send()
    }

    func hideMini() {
        miniPanel?.orderOut(nil)
        Stopwatch.shared.objectWillChange.send()
    }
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

func formatTime(_ t: TimeInterval) -> String {
    let cs = Int((max(0, t) * 100).rounded(.down))   // Hundertstel
    let h = cs / 360_000
    let m = (cs / 6_000) % 60
    let s = (cs / 100) % 60
    let c = cs % 100
    if h > 0 {
        return String(format: "%d:%02d:%02d,%02d", h, m, s, c)
    }
    return String(format: "%02d:%02d,%02d", m, s, c)
}

// MARK: - Mini-Fenster

struct MiniView: View {
    @ObservedObject var sw: Stopwatch
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 0.01, paused: !sw.isRunning)) { _ in
                Text(formatTime(sw.elapsed))
                    .font(.system(size: 28, weight: .medium, design: .rounded).monospacedDigit())
            }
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

// MARK: - Hauptfenster

struct ContentView: View {
    @ObservedObject private var sw = Stopwatch.shared

    var body: some View {
        VStack(spacing: 24) {
            // Zeitanzeige
            TimelineView(.animation(minimumInterval: 0.01, paused: !sw.isRunning)) { _ in
                Text(formatTime(sw.elapsed))
                    .font(.system(size: 60, weight: .light, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(.top, 28)
            .padding(.horizontal)

            // Knöpfe
            HStack(spacing: 48) {
                Button(sw.isRunning ? "Runde" : "Zurücksetzen") {
                    sw.isRunning ? sw.lap() : sw.reset()
                }
                .buttonStyle(RoundButtonStyle(color: .gray))
                .disabled(!sw.isRunning && sw.accumulated == 0)
                .opacity(!sw.isRunning && sw.accumulated == 0 ? 0.4 : 1)

                Button(sw.isRunning ? "Stopp" : "Start") {
                    sw.toggle()
                }
                .buttonStyle(RoundButtonStyle(color: sw.isRunning ? .red : .green))
                .keyboardShortcut(.space, modifiers: [])
            }

            Button {
                AppDelegate.shared?.toggleMini()
            } label: {
                Label((AppDelegate.shared?.isMiniVisible ?? false) ? "Mini-Fenster ausblenden"
                                                                   : "Mini-Fenster (schwebend)",
                      systemImage: "pip")
            }

            // Rundenliste
            if sw.laps.isEmpty {
                Spacer()
                Text("Leertaste: Start/Stopp · L: Runde · R: Zurücksetzen · M: Mini-Fenster")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.bottom, 16)
            } else {
                List(sw.laps) { lap in
                    HStack {
                        Text("Runde \(lap.number)")
                        Spacer()
                        Text(formatTime(lap.split))
                            .font(.body.monospacedDigit())
                    }
                    .foregroundStyle(color(for: lap))
                }
            }
        }
        .background(shortcutButtons)
    }

    // Schnellste Runde grün, langsamste rot (ab 2 Runden)
    private func color(for lap: Lap) -> Color {
        guard sw.laps.count >= 2 else { return .primary }
        let splits = sw.laps.map(\.split)
        if lap.split == splits.min() { return .green }
        if lap.split == splits.max() { return .red }
        return .primary
    }

    // Unsichtbare Knöpfe, damit L, R und M als Tastenkürzel funktionieren
    private var shortcutButtons: some View {
        ZStack {
            Button("Runde") { sw.lap() }
                .keyboardShortcut("l", modifiers: [])
            Button("Zurücksetzen") { if !sw.isRunning { sw.reset() } }
                .keyboardShortcut("r", modifiers: [])
            Button("Mini-Fenster") { AppDelegate.shared?.toggleMini() }
                .keyboardShortcut("m", modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

struct RoundButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .foregroundStyle(color)
            .frame(width: 96, height: 96)
            .background(
                Circle().fill(color.opacity(configuration.isPressed ? 0.35 : 0.18))
            )
            .contentShape(Circle())
    }
}
