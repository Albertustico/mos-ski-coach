# Claude Bridge

Ein kleiner Dienst für deinen PC. MO'S schickt Ideen als Aufträge, der PC schickt Berichte zurück. Er braucht nur Node.js ab Version 20 und lädt nichts nach.

## Einrichten
Alle Befehle im Ordner `tools/claude-bridge`:

1. Projekt freigeben: `node bridge.mjs allow "Mein Spiel" "C:\Pfad\zum\Projekt"`
2. Code erzeugen: `node bridge.mjs pair iPhone`
3. Dienst starten: `node bridge.mjs serve`. Er zeigt die Adresse des PCs. Fragt Windows nach der Firewall, erlaube nur private Netzwerke.
4. In MO'S unter Operations, Claude Bridge die Adresse und den Code eintippen.

Beenden mit Strg+C. Der Dienst startet nie von selbst.

## Was passiert
- Ein Auftrag wird zur Datei `.mos/inbox/<Nummer>.md` im Projekt. In Claude Code kannst du dann zum Beispiel sagen: „Lies die Aufträge in .mos/inbox.“
- Bericht zurückschicken: `node bridge.mjs report "Mein Spiel" --title "Karte fertig" --status done --order <Nummer> --file bericht.md`
- MO'S holt Berichte, wenn die App offen und im selben Netz ist.

## Sicherheit
- Der Dienst führt keine Befehle aus und öffnet nur freigegebene Ordner.
- Alles ist mit AES-256-GCM verschlüsselt. Der Schlüssel liegt in `.mos-bridge/config.json` in deinem Benutzerordner. Gib diese Datei nicht weiter.
- Nur Adressen aus privaten Netzen kommen durch. Öffne keinen Port am Router.
- iPhone verloren: `node bridge.mjs unpair iPhone`.
- Lege `.mos/` in die `.gitignore` deines Projekts, wenn es öffentlich ist.

Test: `node --test`
