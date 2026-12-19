# Prüfung der Berechtigungen und der Signatur

| Punkt | Soll | Wie geprüft |
|---|---|---|
| App-Targets | genau eines, dazu zwei Test-Targets, die nicht in der IPA sind | `ios/project.yml`, `verify_ipa.py` |
| Extensions (.appex) | keine | Build-Schritt und `verify_ipa.py` |
| Entitlements | keine Datei, keine in der App | Build-Schritt mit `codesign` |
| Bundle-ID | `com.mos.skicoach` | `verify_ipa.py` |
| Geräte | iPhone und iPad, ab iOS 17.0, arm64 | `verify_ipa.py` |
| Signatur | keine, Sideloadly signiert | `verify_ipa.py` |
| WidgetKit, FamilyControls, NetworkExtension, App Groups, Push, iCloud, Siri | nicht enthalten | Suche im Projekt |

## Hintergrundmodi
| Modus | Wofür |
|---|---|
| audio | Vorleser, Memos, Ansagen während Lauf und Abfahrt |
| location | Aufzeichnung von Ski und Lauf, Haltestellen-Wecker |
| bluetooth-central | Sensoren am Skischuh |

Sie laufen nur, solange die Funktion aktiv ist.

## Was nicht garantiert ist
Ob Sideloadly die App auf deinem Gerät signiert und startet, zeigt erst die Installation. Mit kostenloser Apple-ID gilt die Signatur üblicherweise sieben Tage, und es sind nur wenige solcher Apps gleichzeitig möglich. Apple kann das ändern. Das Ergebnis der letzten Dateiprüfung steht in `dist/BUILD_REPORT.md`.
