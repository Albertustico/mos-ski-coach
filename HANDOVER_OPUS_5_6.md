# Kapitel 1 – Aktueller Status & Git-Stand

Arbeitsverzeichnis `C:\DAS STEAM GAME\mos-ski-coach`. Nur dieses eigenständige Projekt bearbeiten. Remote [Albertustico/mos-ski-coach](https://github.com/Albertustico/mos-ski-coach), Branch `codex/ski-coach-atom`.

- Aktiver Quellstand [3d1843a](https://github.com/Albertustico/mos-ski-coach/commit/3d1843acc17c95da0ae302961a700e228badf619) auf 9ce239f. 23 Dateien, 2.9 (11) in project.yml. Der darauffolgende Commit enthält diese Übergabe. HEAD mit `git log -2 --oneline` prüfen. Beide Commits tragen [skip ci] gemäß Stoppauftrag. Für 2.9 liegen weder Kompilierung noch Testlauf noch IPA vor.
- Letzte verifizierte App **2.8 (10)** aus 6bbef25. [iOS 50892537498](https://github.com/Albertustico/mos-ski-coach/actions/runs/50892537498) erfolgreich, 84 macOS-Tests, 82 lokale Swift-Tests. [Simulator 50892548435](https://github.com/Albertustico/mos-ski-coach/actions/runs/50892548435) erfolgreich mit bestätigter Bewegungsfreigabe und 22 Zuständen auf iPhone 13 mini. 9ce239f dokumentiert diese Version.
- Lokal `ios/out/Mos.ipa` unsigniert, 42.484.331 Bytes, SHA-256 `78b76af26da62adf138263a32c203bcd11db171f6c09a3afaf902d953ad1d058`. Bundle com.mos.skicoach, iPhone und iPad. `ios/out/Vergleich-2.8.html` sowie älter `ios/out/Vergleich.html`. `ios/build/50892548435/view0.png` bis `view21.png`. Noch kein Vergleich-2.9.html. Diese Dateien sind lokal und nicht Teil eines frischen Klons.
- Kein offener Entwicklungsauftrag während des Stopps. Letzte Prioritätsänderung des Nutzers beachten. **UI ausschließlich gegen Videos abgleichen**, keine alten WhatsApp-Bilder als Soll-Layout. Firmware und CAD in 2.9 unangetastet lassen.
- Lokale Eingaben außerhalb von Git sind `audio/carv_voice/`, `dist/`, `maps/elevation_dem/`, `maps/offline_alps/` und `tools/piper/`. Nicht löschen oder pauschal hinzufügen. Neue Kartenprodukte zusätzlich lokal in `ios/out/Alps-3d1843a.zip` gesichert, ZIP-Integrität geprüft. Keine privaten Referenzen oder heruntergeladenen Videobilder ins Repository aufnehmen.

# Kapitel 2 – Vollständige Ordner- & Architektur-Übersicht

~~~text
mos-ski-coach/
├── HANDOVER_TO_CLAUDE.md         bisherige Übergabe, BLE-Layout, Hardwaretests
├── docs/
│   ├── VIDEO_REVIEW.md           Zeitmarken und Grenzen der ersten vier Reviews
│   └── CARV_2_COMPLETE_425.md     generiertes Verzeichnis mit 425 + 546 Texten
├── ios/
│   ├── project.yml               XcodeGen, Buildnummer, Berechtigungen, Ressourcen
│   ├── Mos/App/
│   │   ├── MosApp.swift          App-Einstieg
│   │   ├── AppModel.swift        MainActor, Modi, Sprachantworten, Training, Speichern
│   │   ├── SkiSession.swift      serielle Sensorverarbeitung, GPS, Barometer, Journal
│   │   ├── VoiceCommandEngine.swift  deutsches On-Device-Speech und Mikrofon
│   │   └── Theme.swift           Darstellungsgrundlagen
│   ├── Mos/Views/
│   │   ├── SeasonShell.swift     Home, Coaching, Ski, Community, More, Debug-Routing
│   │   ├── SkiPanel.swift        Moduswahl, Legacy, FeedbackOptions
│   │   ├── SkiView.swift         Live-Cockpit und ProgramView
│   │   ├── SkillLibrary.swift    Übungen, Radar, Saison und Tipps
│   │   ├── ActivityView.swift    Abfahrten, Karte, Replay und Export
│   │   ├── SegmentInspector.swift  Abschnitts- und Messwertdetails
│   │   ├── SkiIQ.swift           Score-Details
│   │   └── RiderWall.swift       Profil, Bestleistungen und Trophäen
│   ├── Mos/Resources/
│   │   ├── Voice/                english.json, segments.json und 150 MP3s
│   │   └── Maps/                 SkiWelt-Karten und österreichische Pistenlinien
│   ├── Packages/MosKit/
│   │   ├── Package.swift         Swift-Paket
│   │   ├── Sources/
│   │   │   ├── MosBLE/           Protocol.swift, SensorManager.swift, zwei Sensoren
│   │   │   ├── MosFusion/        SessionEngine, Turns, TurnQuality, Score, Slope,
│   │   │   │                     AISwingClassifier, PauseGate, ContextScore
│   │   │   ├── MosCoachCore/     Coach, Programs, FlowCoach, SeasonSkills, Coach29,
│   │   │   │                     OfflineCoach und DebriefCueRouter
│   │   │   ├── MosCoach/         MosVoice.swift und IOSDucking.swift
│   │   │   ├── MosStore/         Models.swift, SwiftData und Sitzungsdaten
│   │   │   ├── MosMapCore/       StyleBuilder.swift, Kartenstil
│   │   │   ├── MosMap/           MosMapView.swift und MapDownloader.swift
│   │   │   └── MosVideo/         VideoOverlay.swift
│   │   └── Tests/                MosFusionTests, MosCoachCoreTests, ResourceTests
│   ├── build/                    lokale Logs, Simulatorbilder, Videoauswertung
│   └── out/                      lokale IPA, Vergleiche, Kartenarchiv
├── firmware/
│   ├── mos_fw/                   mos_fw.ino, side_config.h, gatt.h, mahony.h,
│   │                             power.h, capsule.h, ROUND2_REFERENCE.hpp
│   ├── build.ps1                 Firmware-Build für M5StickC PLUS2 mit MPU6886
│   └── out/                      MOS_LEFT.bin und MOS_RIGHT.bin
├── cad/
│   ├── mos_capsule.scad          M A L, 45-mm-Gurt, getrennte Deckel
│   ├── export.ps1                Exportwerkzeug
│   ├── JLC3DP_ORDER_GUIDE.md     Einkauf und Montage, dazu MATERIALS.csv
│   └── MAL_JLC3DP_LUXURY.zip     aktueller Teilesatz, siehe Kapitel 3
├── audio/carv_voice/             lokale ElevenLabs-Quellen block_1 bis block_8
├── tools/                        slice_voice_blocks.py, voice_blocks.json,
│                                 voice_lines.json, voice_matrix.json, swift_test.ps1
├── maps/                         build_maps.py, geojson_to_pmtiles.py, extract_alps.py,
│                                 render_alps.py, cache/, offline_alps/, elevation_dem/
└── .github/workflows/            ios.yml, simulator.yml, maps.yml
~~~

Datenweg vom 88-Byte-Paket über MosBLE → SkiSession → SessionEngine → TurnMetrics und FinishedRun → AppModel → MosStore und Views. MosCoachCore wählt Cues, MosVoice spielt vorhandene Dateien oder en-US-Sprachsynthese. VoiceCommandEngine liefert deutschen Text an AppModel. PisteIndex nutzt Höhen entlang der Linien für den Steilheitskontext. Die PMTiles-Datei ist davon getrennt für die Darstellung zuständig. Den tatsächlichen Speicherort einzelner Referenzmodule mit `git ls-files` prüfen.

# Kapitel 3 – Was bereits 100 % fertig ist

Der belegte Umfang bezieht sich auf erzeugte Dateien, implementierte Funktionen und dokumentierte Prüfungen. Es besteht keine Freigabe als identische Carv-Implementierung oder als Serienhardware.

- 2.8 enthält fünf Hauptmodi Track, Learn, Train, Active Coach und Monitor. Legacy enthält Takttraining, Saisonstart sowie Rhythmus-, Winkel- und schnelle Schwung-Challenges. Active Coach bildet nach zehn gültigen Schwüngen eine Basis und steigert Ziele bei 10, 20 und 30 Treffern. Monitor, adaptive und feste Ziele sowie optionale Töne und Serienansagen sind integriert.
- Lokale Auswertung von Balance, Edging, Rotary und Rhythm, fünf Disziplinen, Saisonbestwerten, bis zu fünf besten aus den letzten 50 Abschnitten, 30 Trainingsstufen und 16 Treffern aus 20. Segmentfilter, Einzelkurven, Telemetrie, mittlerer Kantenverlauf, Entlastungsschätzung, Fahrerprofil, lokale Bestleistungen, Tipps, Offline-Karten, Videoimport und HUD-Export vorhanden.
- Acht Quellen verarbeitet. 150 Einzel-MP3s in der 2.8-IPA bytegleich geprüft, 425 Texte insgesamt, davon 275 über TTS. Ducking, drei generative Loops, manuelle deutsche Offline-Fragen mit sechs Sekunden, Mediensteuerung und vierteiliger Liftbericht mit Drillübernahme integriert. Tatsächliches AirPods-Verhalten offen.
- Tests und Artefakte gemäß Kapitel 1. Geprüfte Bereiche umfassen Audioabdeckung, Streaks, Liftbericht, Zielwerte, Saisonfenster und Entlastung. Bestehende Tests prüfen keine vollständige reale Fahrt.
- Firmwareimages für beide Seiten je 8.388.608 Bytes laut bisheriger Übergabe. Sieben digital geprüfte STL-Dateien im Luxury-Satz sind body_shell.stl, front_plate_left.stl, front_plate_right.stl, hinged_clip.stl, usb_flap.stl, light_pipe.stl und metal_latch.stl. Vorschau `cad/preview_mal_luxury.png`. Ältere PRO- und MORITZ-Varianten nicht mischen.
- Abgeschlossene Dateierzeugung für 2.9 umfasst 546 verschiedene zusätzliche englische Texte, 971 Registry-Einträge insgesamt und weiterhin 150 Studioaufnahmen. Die Alpenextraktion lieferte 41.749 Pistenlinien und 8.764 Liftlinien. Das PMTiles-Archiv hat einen v3-Header. Der Import auf iOS ist noch ungeprüft.

# Kapitel 4 – Offene Baustellen & bekannte Lücken für Opus 5.6

1. **P0 – Zwischenstand bauen und absichern.** 3d1843a wurde nur mit git diff --check und einzelnen Datei- und Zählprüfungen kontrolliert. Kein Swift-Lauf nach den Änderungen. ResourceTests und ios.yml erwarten jetzt 971 Texte. Tests für Wake, Ask, RecentCueHistory, Trophy und PauseGate noch schreiben. Audio- und SwiftUI-Code braucht zusätzlich den Apple-Build.
2. **P0 – Videoreferenz.** [Neues Review](https://www.youtube.com/watch?v=UJXiVXr5B5g&t=333s) unter `ios/build/vid29/` mit frames.tsv, Kontaktbögen und 1.682 Prüfbildern. Vollständiger Decoderlauf laut video29.log mit 50.209 Frames bei 30 fps. Sichtprüfung unvollständig. 333–350 s zeigen Karte, Übersicht, Rotary und Edging mit Doppelspur. 355–365 s zeigen Audioauswahl und aktiven Ski-Screen. 515–530 s zeigen Custom Audio und Fokus. Ab 600 s weiter sichten. [50-Tage-Review](https://www.youtube.com/watch?v=J-86QyL9Nr4&t=790s) in fast1, Profil ab 790 s, Community 934 s, Audio 1032–1182 s, Coaching 1223–1286 s. [2026](https://www.youtube.com/watch?v=PSJlteQoDnE&t=106s) in rv0, [First Impressions](https://www.youtube.com/watch?v=seR_hWqj7wg&t=929s) in rv3. [Personal Ski Coaching](https://www.youtube.com/watch?v=C8VxVx8DTTA) in rv2 nur 72 Vorschaubilder und Untertitel. Drei frühere vollständige Streams zusammen 123.938 automatisch erfasste Frames. Keine vollständige semantische Einzelprüfung. Die Videos zeigen verschiedene Versionen. Layout, Diagramme, Moduswahl, Profil und Karten je Szene dokumentieren. Keine Pixelgleichheit behaupten. Vergleich-2.9.html neu mit Zeitmarken, Quellen, Szenenausschnitten und Simulatorzuständen bauen. Keine alten Referenzbilder als Soll übernehmen. Fehlende Szenen sichtbar kennzeichnen. iPad separat prüfen.
3. **P0 – Sprache.** Wakeword-Schalter, On-Device-Anforderung, Lautstärkeschwelle, Ping, 48-s-Neustart und sechs Sekunden Folgefenster sind Entwürfe. Erlaubnisverweigerung, UI-Indikator, Lift, Fahrt, Stillstand, Abbruch, Musik und Audio-Routing prüfen. Insbesondere darf eine aktive Frage beim Beschleunigen nicht weiterlaufen. Finales Erkennungsergebnis direkt nach dem Weckwort, Wiedereinstieg nach Fehlern und Selbsttrigger durch Coach-Audio prüfen. 15 neue Ask-Intents einschließlich Musikwechsel, Ziel, Edging und Tagesvergleich sind regelbasiert. „Symmetrie“ verwendet momentan Edge Similarity der letzten fünf gültigen Kurven der letzten gespeicherten Abfahrt. Fachlich getrennte Links-/Rechts-Symmetrie und laufende Fahrt ergänzen.
4. **P1 – Voice-Matrix.** 821 Texte ohne Studioaufnahme. Aktuelle 546 Zusätze kombinieren 13 Kontexte mit je 7 Anfängen und 6 Enden. Englische Natürlichkeit, Auslösekontext und Lernbezug prüfen. Die 40er-Historie merkt ganze Wiedergabestarts, keine einzelnen Satzbausteine. Sie filtert nur ausgewählte Varianten. Bei liveAudio wird der bisherige Schwachpunkt-Hinweis teilweise verdrängt. Der fünfte Liftbaustein ist ein optionaler Vergleich mit dem seit Einführung gespeicherten Bestwert. Er fehlt unter anderem bei fehlender Referenz und kann bei erschöpften Varianten ausfallen. Kein echter Buddy-Vergleich. Bisherige Bestwerte aus Historie initialisieren. Direkter Sitzungsabschluss kann andere Filter verwenden.
5. **P1 – 19 Trophäen.** Sechs IQ-, vier Winkel-, vier Serien-, drei Tageshöhenziele und zwei Sonderabzeichen in Coach29.swift. RiderWall zeigt Fortschritt, AppModel rekonstruiert aus Runs. Freischaltmeldung und Haptik gegen doppelte Meldungen, Lücken, Datenlöschung und Tageswechsel testen. Annahmen für Early Bird sind Abfahrt vor 9 Uhr und für All-Weather vier geschätzte Schneegruppen. Keine verifizierte erste Liftfahrt oder Wetterhistorie. Vollständiger Carv-Katalog, externe Ranglisten, Original-Filmlektionen und Resortverläufe fehlen. Große Historien nicht dauerhaft auf dem MainActor dekodieren.
6. **P1 – Sturzfilter.** PauseGate versucht Stoß über 3,5 g mit Stillstand unter 1 m/s innerhalb 3 s und 0,6 s Bestätigung zu verbinden. Normales Warten ab 1,5 s. GPS-Alter, negative Geschwindigkeiten, wiederholte Impulse und Zustandswechsel zu Pause prüfen. Rückwirkendes Entfernen muss Run-Zähler, Scores, Coachingserien und Journal konsistent halten. Kein Sturznotruf.
7. **P1 – Alpen.** Alle sieben lokalen .hgt.gz sind HTML-Dokumente. Originale unverändert. Ersatz aus 771 öffentlichen AWS-Terrain-Kacheln auf Zoom 11 und vorhandenem Cache auf Zoom 13. `maps/offline_alps/ski_lines_alps.json` und `ski_alps.pmtiles` einzeln über Settings importieren. App prüft Dateinamen und Größen. Höhenwerte sind Näherungen. Auf einem Testgerät Validierung, Speicher, Neustart, Kartenaktualisierung und Rückkehr zum eingebauten Österreich-Datensatz prüfen. Externer Layer ersetzt die Pistenquelle und ergänzt keine vollständige Alpen-Grundkarte. OSM- und DEM-Quellen sowie Lizenzangaben vor Weitergabe prüfen.
8. **P2 – Geräteprüfung.** Zwei M5StickC PLUS2, realer 45-mm-Strap, BLE-Verluste, reale Abfahrten, Kalibrierung, Akku, TFT-Lichtleiter und Ladeerkennung testen. ESP32-Chiptemperatur ist kein Akkuwert. Ladezustand ist geschätzt. Keine Zusage zu −10/−20 °C, Dichtheit oder Belastbarkeit. TPU-Mindestmaße klären. Ballastfach 15 × 15 × 3 mm fasst etwa 5,4 g Stahl. Keine Hardwareänderungen ohne neuen Auftrag.

# Kapitel 5 – Sofortiger Start-Workflow für Claude Opus 5.6

Zuerst diese Übergabe, danach docs/VIDEO_REVIEW.md und die Hardware- und BLE-Abschnitte in HANDOVER_TO_CLAUDE.md lesen. Danach den Quell-Diff, AppModel, VoiceCommandEngine, Coach29, MosVoice, PauseGate, SessionEngine, SkiSession, RiderWall, SeasonShell und die Workflows prüfen. Der Benutzer hat die Arbeit für diese Übergabe gestoppt. Folgende Befehle sind für die Wiederaufnahme.

~~~powershell
Set-Location -LiteralPath 'C:\DAS STEAM GAME\mos-ski-coach'
git status -sb
git log -3 --oneline
git diff --stat 9ce239f 3d1843a
git diff 9ce239f 3d1843a -- ios/Mos/App
Get-Content .github/workflows/ios.yml
Get-Content .github/workflows/simulator.yml
.\tools\swift_test.ps1
~~~

Nach der ersten Diagnose die fehlenden Tests aus Kapitel 4 ergänzen. Unter macOS die Paketprüfung und den App-Build gemäß Workflow ausführen.

~~~bash
swift test --package-path ios/Packages/MosKit --filter 'MosFusionTests|MosCoachCoreTests'
cd ios
xcodegen generate
xcodebuild -project Mos.xcodeproj -scheme Mos -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
~~~

Optionale Reproduktion der Daten in PowerShell. Audio zunächst in einen separaten Prüfordner schneiden. ffmpeg, Python-Umgebung und Quellen prüfen. Für Karten werden osmium, Pillow und die Abhängigkeiten aus geojson_to_pmtiles.py benötigt. --fetch nur bei benötigtem Netzwerkabruf der Höhenkacheln. Cache bei geändertem PBF auf Aktualität prüfen.

~~~powershell
python tools/slice_voice_blocks.py --out ios/build/voice29-check
$env:PYTHONPATH = 'ios/build/geo29'
python maps/extract_alps.py
python maps/render_alps.py
~~~

Nach Prüfung gezielt nur geänderte Projektdateien stagen, `git diff --cached --check` ausführen und regulär committen. Ein Push startet iOS automatisch. Für unveränderten Stand alternativ `gh workflow run ios.yml --ref codex/ski-coach-atom` verwenden. Simulator separat starten. Nur Läufe mit der korrekten Quell-SHA auswerten.

~~~powershell
git push origin codex/ski-coach-atom
gh workflow run simulator.yml --ref codex/ski-coach-atom
gh run list -b codex/ski-coach-atom -L 5
$sha = git rev-parse HEAD
$ios = gh run list -w ios.yml --commit $sha -L 1 --json databaseId --jq '.[0].databaseId'
$sim = gh run list -w simulator.yml --commit $sha -L 1 --json databaseId --jq '.[0].databaseId'
gh run watch $ios --exit-status
gh run watch $sim --exit-status
gh run download $ios -n Mos.ipa -D "ios/build/$ios"
gh run download $sim -n simulator -D "ios/build/$sim"
~~~

Bei Fehlern `gh run view $ios --log-failed` bzw. den Simulatorlauf öffnen. Vor Ersatz der letzten grünen IPA ZIP, Info.plist 2.9 (11), Familie 1 und 2, Karten, 971 Texte, 150 Audiodateien sowie das Simulatorprotokoll prüfen. Erst dann Mos.ipa sichern und ersetzen, den videobasierten Vergleich lokal erzeugen und Übergabe aktualisieren.
