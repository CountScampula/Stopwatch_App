# Stoppuhr für macOS

Eine kleine native Stoppuhr für macOS (SwiftUI, ab macOS 12) mit Runden und einem schwebenden Mini-Fenster, das immer im Vordergrund bleibt.

## Funktionen

- Start/Stopp mit Hundertstelsekunden, ab einer Stunde mit Stundenanzeige
- Runden: schnellste Runde grün, langsamste rot
- Schwebendes Mini-Fenster: liegt über allen Fenstern, ist auf allen Schreibtischen und über Vollbild-Apps sichtbar, verschiebbar und nimmt der aktiven App beim Klicken nicht den Fokus
- Misst mit der monotonen Systemuhr (unabhängig von Zeitumstellungen)

## Tastenkürzel (Hauptfenster)

| Taste      | Aktion              |
|------------|---------------------|
| Leertaste  | Start / Stopp       |
| L          | Runde               |
| R          | Zurücksetzen        |
| M          | Mini-Fenster ein/aus|
| ⌘Q         | Beenden             |

## Bauen

Voraussetzung: Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
open Stoppuhr.app
```

Das Skript erzeugt `Stoppuhr.app` und signiert sie ad hoc für den eigenen Mac. Die App kann danach in den Programme-Ordner gezogen werden.

Ohne App-Bundle zum schnellen Testen:

```sh
swiftc -parse-as-library -O Stoppuhr.swift -o Stoppuhr
./Stoppuhr
```
