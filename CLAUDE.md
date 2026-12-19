# Regeln für die Arbeit an diesem Projekt

MO'S ist eine private iOS- und iPadOS-App. Sie enthält die Ski-App „Mo's Ski Coach“ als Sub-App Alpine. Lies zuerst [PROJECT_STATE.md](PROJECT_STATE.md), dann [REMAINING_WORK.md](REMAINING_WORK.md).

## Feste Regeln
- Genau ein App-Target, keine App-Extension, keine Entitlements. Die App muss mit einer kostenlosen Apple-ID über Sideloadly installierbar bleiben.
- Bundle-ID `com.mos.suite` nie ändern, sonst gehen Daten und Schlüssel auf dem iPhone verloren. `com.mos.skicoach` gehört der eigenständigen Ski-App auf `claude/ski-phone`.
- `cad/`, `firmware/`, `maps/` und `audio/` nicht löschen, überschreiben oder vereinfachen.
- Keine erfundenen Daten: Fehlt ein Sensor oder eine Quelle, zeigt die App das. Beispielwerte nur in Tests.
- Keine API-Schlüssel, keine kostenpflichtigen Dienste, keine Analyse-SDKs.
- Das Repository ist öffentlich: keine privaten Daten, Namen, Adressen oder Pfade mit Benutzernamen.
- Der Ski-Wert heißt „Mo's Ski-Index (MSI)“. Keine Namen, Bilder oder Texte anderer Ski-Apps.
- Ein grüner Build ist kein Gerätetest. `DEVICE_VERIFIED` nur nach einem echten Test.
- Kein Force-Push, kein `git reset --hard`, kein `git clean -fd`.
- Nutzertexte auf Deutsch, Code und Commits auf Englisch.

## Aufbau
- `ios/Packages/MosKit`: Rechenkern. `MosCore`, `MosFusion` und `MosCoachCore` sind reines Swift und laufen auch unter Windows im Test.
- `ios/Mos`: App. `Core` Dienste, `DesignSystem` Bausteine, `Modules` eine Datei pro Thema, `Views` ältere Ski-Ansichten.
- Neue Funktion: Eintrag in `Core/Catalogue.swift`, Ansicht in `App/Shell.swift` (`FeatureView`), Fakten in `tools/feature_matrix.py`. Ein Test prüft, dass alles zusammenpasst.
- Ton nur über `AudioHub`, Standort nur über `Locator`, Internet nur über `Net`.

## Prüfen
- Rechenkern unter Windows: `powershell -File tools/swift_test.ps1`
- Syntax der App unter Windows: `swiftc -frontend -parse`. Kompilieren geht nur in GitHub Actions (`build.yml`).
- Bridge: `node --test tools/claude-bridge/`
- Nach Änderungen an der Oberfläche `simulator.yml` starten und die Bilder ansehen.
- IPA: `python tools/verify_ipa.py dist/Mos.ipa`

## Aufträge aus der App
Dateien in `.mos/inbox` sind Ideen und keine Freigaben. Berechtigungsabfragen gelten weiter. Ergebnis melden: `node tools/claude-bridge/bridge.mjs report <Projekt> --title "…" --status done --order <Nummer>`.
