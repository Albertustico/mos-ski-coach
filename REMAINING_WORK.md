# Was noch offen ist

## Braucht Moritz
1. **Installation mit Sideloadly** und danach die Punkte in [DEVICE_TEST_CHECKLIST.md](DEVICE_TEST_CHECKLIST.md). Ohne sie ist nichts am Gerät bestätigt.
2. **Ski-Sensoren** bauen (Einkaufsliste, cad, firmware). Ohne sie gibt es keine Kantenwinkel und keinen Ski-Index. Der Handy-Modus zählt Schwünge und schätzt die Schräglage, siehe [docs/PHONE_MODE.md](docs/PHONE_MODE.md).
3. **Entscheidung zur Kennung:** MO'S und die eigenständige Ski-App haben dieselbe Bundle-ID und ersetzen sich gegenseitig. Am einfachsten vor der ersten Installation zu ändern, später gehen Daten verloren.
4. **Entscheidung zum Pull Request:** Er ist ein Entwurf. Zusammenführen nur auf deine Ansage.

## Grenzen, die bleiben
| Wunsch | Grund | Was die App stattdessen macht |
|---|---|---|
| Bling direkt anbinden | keine offene Schnittstelle | CSV-Import, Eingabe, Sprache |
| Aktienkurse live | keine kostenlose offene Quelle ohne Schlüssel gefunden | Kurse von Hand oder als CSV, Krypto und Währungen live |
| Fremde Apps sperren | braucht bezahltes Entwicklerkonto | Pushscroll führt ein Zeitguthaben, sperrt aber nichts |
| Werbung in allen Apps sperren | braucht eine Netzwerk-Erweiterung | Blocker nur im eigenen Browser |
| JARVIS als freies Sprachmodell | kostenpflichtig oder zu groß | feste Befehle und Antworten aus eigenen Daten |
| Ständiges Zuhören oder Regeln bei geschlossener App | iOS beendet Apps | Knopf zum Sprechen, Erinnerungen werden vorher geplant |
| Widgets, Siri, Live-Aktivitäten | Extension oder Berechtigung, nicht sicher mit kostenloser Apple-ID | Schnellzugriff auf Home |
| Übersetzung auf iOS 17 | Apple bietet sie Apps erst ab iOS 18 | Hinweis in der App |
| Hörmonitor ohne Verzögerung über Bluetooth | Bluetooth selbst ist langsam | Verzögerung wird angezeigt, Kabel empfohlen |
| AGB anderer Apps mitlesen | iOS trennt Apps | Screenshot, Text oder Adresse prüfen |

## Technisch noch unbestätigt
- Handschrift im Hausaufgabenheft: Die Texterkennung ist nur mit gedruckter Schrift automatisch geprüft.
- Sprunghöhe, Wiederholungszähler und Ballverfolgung sind mit berechneten Bewegungen geprüft, nicht mit echten Videos.
- Handy-Modus für Ski: nur mit berechneten Daten geprüft, noch nicht auf Schnee.
- Akku, Wärme und Startzeit sind nicht gemessen.
- Einige Compilerwarnungen zu Swift 6 sind offen. Die App baut mit Swift 5.
