# Mos.ipa installieren

Du brauchst: Windows-PC, USB-Kabel, iPhone oder iPad ab iOS 17, eine kostenlose Apple-ID.

MO'S hat eine eigene Kennung (`com.mos.suite`) und soll neben der eigenständigen Ski-App laufen, ohne sie zu ersetzen. Daten aus der Ski-App werden nicht übernommen. MO'S belegt einen weiteren der üblicherweise drei Plätze einer kostenlosen Apple-ID.

Die Datei liegt auf dem PC in `dist` oder hier zum Laden: https://github.com/Albertustico/mos-ski-coach/releases/tag/mos-suite-1 (dort heißt sie `MOS-Suite.ipa`).

1. Lade [Sideloadly](https://sideloadly.io) nur von sideloadly.io. Die Seite nennt auch die passende Version von iTunes und iCloud.
2. Prüfe die Datei, wenn du magst. Das Ergebnis muss zu `Mos.ipa.sha256` passen:
   ```powershell
   Get-FileHash .\dist\Mos.ipa -Algorithm SHA256
   ```
3. iPhone anschließen und „Diesem Computer vertrauen“ antippen.
4. In Sideloadly `dist\Mos.ipa` auswählen, deine Apple-ID eintragen, Start drücken. Dein Passwort gibst nur du dort ein.
5. Auf dem iPhone: Einstellungen, Allgemein, VPN und Geräteverwaltung, deine Apple-ID, Vertrauen.
6. Einstellungen, Datenschutz und Sicherheit, Entwicklermodus einschalten. Das iPhone startet neu.
7. MO'S öffnen.

## Alle sieben Tage
Die Signatur einer kostenlosen Apple-ID läuft üblicherweise nach sieben Tagen ab. Dann Schritt 3 und 4 wiederholen, immer mit **derselben Apple-ID** und ohne die App zu löschen.

## Backup
Daten bleiben beim erneuten Signieren normalerweise erhalten, sicher ist das nicht.
1. Vorher in MO'S: Shield, Backup, Passwort wählen, sichern, Datei in „Dateien“ oder auf dem PC ablegen.
2. Nach einer Neuinstallation: Shield, Backup, Datei laden, Passwort eingeben. Einträge, die es schon gibt, werden nicht verdoppelt.
3. Öffnet sich der Tresor nach einem Wechsel der Apple-ID nicht mehr, hol ihn aus dem Backup zurück.

Ohne Passwort kann niemand das Backup öffnen, auch ich nicht.

## Wenn etwas nicht klappt
- „App kann nicht überprüft werden“: Schritt 5 wiederholen, Internet einschalten.
- „Maximale Anzahl an Apps“: Eine andere selbst installierte App entfernen.
- App schließt sich sofort: Einstellungen, Datenschutz, Analyse, Analysedaten, Eintrag „Mos“ exportieren.
