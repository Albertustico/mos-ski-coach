# Architektur

## Schichten
| Schicht | Ort | Aufgabe |
|---|---|---|
| Rechenkern | `ios/Packages/MosKit/Sources/MosCore` | Reine Logik ohne iOS: Parser, Formeln, Planung, Krypto |
| Ski-Kern | `MosFusion`, `MosCoachCore`, `MosCoach`, `MosBLE`, `MosVideo`, `MosMap`, `MosStore` | Sensorfusion, Schwünge, Ansagen, Bluetooth, Video, Karte, Skidaten |
| Dienste | `ios/Mos/Core` | Ton, Standort, Netz, Kamera, Mitteilungen, Kalender, Datenbank |
| Bausteine | `ios/Mos/DesignSystem` | Sechs Farbmodi, Karten, Knöpfe, Ringe, Felder |
| Ansichten | `ios/Mos/Modules`, `ios/Mos/Views` | Sub-Apps |
| Rahmen | `ios/Mos/App` | Start, Tabs, iPad-Seitenleiste, Wege |

`Suite` verbindet alles: Datenbank, Dienste, JARVIS, Autopilot, Tresor und Bridge. `Router` kennt fünf Bereiche (Home, Activity, Explore, Life, Control) und für jeden einen eigenen Weg. Auf dem iPad steht links eine Seitenleiste.

## Abweichungen vom Auftrag
- Der Ordner `ios/` bleibt, statt die App ins Hauptverzeichnis zu legen. So bleiben Pfade der Ski-App, Workflows und Dokumente gültig.
- Viele kleine Datenmodelle sind zu wenigen zusammengefasst. Dadurch sind Suche, Backup und Löschen einmal gebaut statt dreißigmal.

| Modell | Deckt ab |
|---|---|
| `Item` mit `kind` | Aufgabe, Hausaufgabe, Prüfung, Note, Sparziel, Konto, Abo, Wunsch, Krypto, Aktie, Ort, Haltestelle, Flug, Kontakt, Kleidung, Outfit, Pflege, Mahlzeit, Produkt, Routine, Balance, Notiz, Frage, Quelle, Frist, Pflicht, Gespräch, Vertrag, Idee, Projekt, Bericht, Sprechübung, Video |
| `Booking` | Einnahmen und Ausgaben in Cent |
| `Flashcard`, `LessonItem` | Karteikarten, Stundenplan |
| `Activity` | Lauf, Kraft, Wiederholungen, Sprung, Übung, Alarmprotokoll |
| `Doc` | Scan, PDF, Text, Aufnahme mit erkanntem Text |
| `Session`, `Run`, `Turn` … | Skidaten aus `MosStore`, unverändert |

Tresor: verschlüsselte Dateien außerhalb der Datenbank, nicht in der Suche. Browser: Einstellungen und gelesene Bedingungen als Dateien.

## Ton
`AudioHub` ist der einzige Besitzer der Audiositzung. Wer Ton braucht, meldet einen Zweck an und wieder ab. Ansagen senken die Musik ab und geben sie danach frei. `Speaker` ordnet Ansagen nach Wichtigkeit, verwirft doppelte und veraltete.

## JARVIS
Text oder Sprache geht durch `IntentParser` (Regeln auf Deutsch) und wird zu einem Befehl oder einer Frage an eigene Daten. Es gibt kein Sprachmodell, und die App sagt das auch.

## Netz
`Net` nutzt nur HTTPS, begrenzt die Größe, speichert Antworten und zeigt das Alter der Daten. Quellen: [DATA_SOURCES.md](DATA_SOURCES.md).

## Claude Bridge
TCP im Heimnetz, jede Nachricht mit AES-256-GCM verschlüsselt. Der Schlüssel entsteht aus einem Code mit 128 Zufallsbits, der nur einmal abgetippt wird. Schutz gegen Wiederholung: Zeitfenster und Nummernspeicher. Der Dienst nimmt nur private Adressen an, schreibt nur in `<Projekt>/.mos/inbox` freigegebener Projekte und startet nie ein Programm. Anleitung: [tools/claude-bridge/README.md](tools/claude-bridge/README.md).

## Build
`.github/workflows/build.yml` läuft bei jedem Push mit Code. Drei Teile laufen gleichzeitig: Tests des Pakets, Tests im Simulator und die unsignierte App. Schritte der App: Auschecken, Offline-Daten prüfen, Xcode und Swift anzeigen, XcodeGen, Projekt erzeugen und prüfen, Pakete laden, Release für Geräte bauen, Info.plist prüfen, arm64, Entitlements und Extensions prüfen, `Payload` packen, SHA-256, IPA prüfen (`tools/verify_ipa.py`), Bericht und IPA hochladen. Fremde Aktionen sind auf feste Commits gesetzt, der Lauf hat nur Leserechte.

`simulator.yml` startet die App von Hand auf iPhone und iPad und macht Bilder.
