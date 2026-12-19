# Änderungen

## MO'S Suite, 19. und 20. Dezember 2026
- Aus „Mo's Ski Coach“ wird MO'S mit zwölf Sub-Apps. Die Ski-App steckt vollständig in Alpine.
- JARVIS: Sprachbefehle mit festen Regeln, Tagesüberblick, Autopilot mit Protokoll, Profile.
- Neuer Rechenkern `MosCore` mit Tests.
- Sechs Designmodi, eigenes Layout für iPad.
- Claude Bridge: verschlüsselte Übergabe von Ideen an den PC im Heimnetz.
- Verschlüsselter Tresor und Backup mit Passwort.
- Bildspeicherort der geladenen Karten korrigiert.
- Cloud-Build prüft die fertige IPA in 17 Punkten und lässt App- und Bedienungstests im Simulator laufen.
- Nach den ersten Simulator-Bildern behoben: JARVIS-Knopf verdeckte „Control“, Wechselkurse trugen ein falsches Eurozeichen, Ski zeigte ohne Sensoren 0° statt „–“, der STOP-Knopf war auf kleinen iPhones abgeschnitten.
- Alpine misst auch ohne Schuhsensoren: iPhone in der Oberschenkeltasche, siehe [docs/PHONE_MODE.md](docs/PHONE_MODE.md).
- MO'S hat die eigene Bundle-ID `com.mos.suite` und läuft neben der eigenständigen Ski-App (`com.mos.skicoach`).

## Davor
Siehe Git-Verlauf bis 6c0565c (Tag `backup/pre-suite-2026-12-19`, nur lokal).
