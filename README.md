# Stoppuhr für macOS

Eine kleine native Stoppuhr mit Timer für macOS (SwiftUI, ab macOS 12, Apple Silicon und Intel) mit Runden, einem schwebenden Mini-Fenster und automatischen Updates.

## Installieren

1. Unter [**Releases**](https://github.com/CountScampula/Stopwatch_App/releases/latest) die Datei `Stoppuhr.dmg` herunterladen.
2. DMG öffnen und **Stoppuhr** in den Ordner **Programme** ziehen.
3. Beim ersten Start blockiert macOS die App, weil sie nicht von Apple notarisiert ist:
   **Systemeinstellungen → Datenschutz & Sicherheit** → ganz unten bei „Stoppuhr wurde blockiert“ auf **Trotzdem öffnen** klicken. Das ist nur einmal nötig.

Danach sucht die App einmal täglich nach Updates und installiert sie nach Rückfrage selbst. Manuell: **Stoppuhr → Nach Updates suchen …**

## Funktionen

- Start/Stopp mit Hundertstelsekunden, ab einer Stunde mit Stundenanzeige
- Runden: schnellste Runde grün, langsamste rot
- Timer (Countdown): Dauer über Stunden/Minuten/Sekunden oder Schnellwahl (1–45 Min.), Fortschrittsring, Pause, Alarmton (wählbar, auf Wunsch wiederholt) und Mitteilung, wenn die App im Hintergrund ist
- Erscheinungsbild: System, Hell oder Dunkel
- Schwebendes Mini-Fenster: liegt über allen Fenstern, ist auf allen Schreibtischen und über Vollbild-Apps sichtbar, verschiebbar und nimmt der aktiven App beim Klicken nicht den Fokus
- Symbol in der Menüleiste: Linksklick öffnet die Stoppuhr als Popover, Rechtsklick ein Menü; die laufende Zeit wird neben dem Symbol angezeigt
- Gelber Fensterknopf minimiert die Uhr in die Menüleiste statt ins Dock (abschaltbar)
- Einstellungen (⌘,): Erscheinungsbild, Timer-Ton, Menüleisten-Symbol, Zeit in der Menüleiste, Dock-Symbol ausblenden, Hundertstel, Mini-Fenster-Ebene, automatische Updates
- Misst mit der monotonen Systemuhr (unabhängig von Zeitumstellungen)
- Automatische Updates über [Sparkle](https://sparkle-project.org)

## Tastenkürzel (Hauptfenster)

| Taste      | Aktion               |
|------------|----------------------|
| Leertaste  | Start / Stopp        |
| L          | Runde                |
| R          | Zurücksetzen         |
| T          | Stoppuhr/Timer wechseln |
| M          | Mini-Fenster ein/aus |
| ⌘,         | Einstellungen        |
| ⌘1         | Stoppuhr-Fenster     |
| ⌘Q         | Beenden              |

## Selbst bauen

Voraussetzung: Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh              # Stoppuhr.app (Version 0.0.0)
./build.sh 1.2.0 dmg    # zusätzlich Stoppuhr.dmg
```

Sparkle wird beim ersten Build automatisch nach `vendor/` geladen.

## Neue Version veröffentlichen

1. Versionsnummer in der Datei `VERSION` erhöhen (z. B. `1.1.0`).
2. Committen und nach `main` pushen.

Der Workflow `.github/workflows/release.yml` baut dann auf GitHub die App, erzeugt die DMG, signiert sie mit dem Sparkle-Schlüssel (Secret `SPARKLE_PRIVATE_KEY`) und legt Tag `v1.1.0` sowie ein Release mit `Stoppuhr.dmg` und `appcast.xml` an. Installierte Apps finden das Update über
`https://github.com/CountScampula/Stopwatch_App/releases/latest/download/appcast.xml`.

Die Versionsnummer muss bei jedem Release höher sein als die vorige.
