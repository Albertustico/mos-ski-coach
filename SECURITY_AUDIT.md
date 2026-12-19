# Sicherheitsprüfung

Stand 19.12.2026. Grundlage: eigene Durchsicht des Codes und automatische Tests. Keine externe Prüfung. Kein System ist unangreifbar.

| Thema | Umsetzung | Geprüft durch |
|---|---|---|
| Geheimnisse im Code | keine Schlüssel, keine Zugangsdaten, kein Konto | Suche im Diff vor jedem Push |
| Tresor | AES-256-GCM je Datei, Zufallsschlüssel im Schlüsselbund, nur nach Face ID oder Code, nur auf diesem Gerät | App-Tests für Verschlüsselung, Face ID nur am Gerät |
| App-Umschalter | Abdeckung bei offenem Tresor, Sperre im Hintergrund | Gerätetest offen |
| Backup | Passwort mit PBKDF2-SHA256 (600.000 Runden), AES-256-GCM, Probelesen nach dem Schreiben | Test: falsches Passwort, veränderte Datei, vollständige Rückgabe |
| Claude Bridge | 128-Bit-Code, AES-256-GCM, Antwort an Anfrage gebunden, Zeitfenster, keine Wiederholung, nur private Adressen, nur freigegebene Ordner, keine Befehle | 8 Tests mit Node, Schlüsselvergleich im App-Test |
| Dokumente und Webseiten | gelten als Daten. Texte darin lösen nichts aus | Aufbau: JARVIS liest keine Dokumente als Befehl |
| Browser | Popups ohne Antippen gesperrt, Kamera und Mikrofon aus, keine App-Links ohne Antippen, privater Modus ohne Speicher | WebKit nimmt die Regeln im Test an, echte Seiten offen |
| Mikrofon und Kamera | nur nach Knopfdruck, aktive Nutzung unter Datenschutz sichtbar | Durchsicht |
| Standort im Hintergrund | nur bei laufender Aufzeichnung oder Haltestellen-Wecker | Gerätetest offen |
| Netz | nur HTTPS über `Net`, Größengrenzen. Ausnahmen: Browser darf http, Bridge im Heimnetz selbst verschlüsselt | Info.plist |
| Dateien | Namen aus Importen und Backups können den Ordner nicht verlassen | App-Test |
| Build | Aktionen auf feste Commits gesetzt, nur Leserechte, keine Geheimnisse | Workflow |

## Bekannte Restrisiken
- Daten außerhalb des Tresors schützt nur die iOS-Verschlüsselung. Wer das entsperrte iPhone hat, sieht sie.
- Der JSON-Export unter Datenschutz ist nicht verschlüsselt. Die App weist darauf hin.
- Wird die App mit einer anderen Apple-ID signiert, kann der Tresorschlüssel fehlen. Dann hilft nur das Backup mit Passwort.
- Der Bridge-Schlüssel liegt auf dem PC in einer Datei. Wer dein Windows-Konto hat, kann ihn lesen.
- Das Repository ist öffentlich. Der Code ist sichtbar, deine Daten sind es nicht.
