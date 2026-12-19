"""Writes FEATURE_MATRIX.md from the catalogue of the app and the facts below.

python tools/feature_matrix.py            write the file
python tools/feature_matrix.py --check    fail when a function has no facts or the file is old
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOGUE = ROOT / "ios/Mos/Core/Catalogue.swift"
OUT = ROOT / "FEATURE_MATRIX.md"

FILES = {"alpine": "Alpine.swift, Views/", "athlete": "Athlete.swift, VideoLab.swift", "audio": "AudioLab.swift, Voice.swift", "academy": "Academy.swift, Documents.swift",
         "finance": "Finance.swift", "explore": "Explore.swift, Sensors.swift", "life": "Life.swift", "shield": "Browser.swift, Vault.swift, Shield.swift",
         "cognitive": "Cognitive.swift", "legal": "Legal.swift", "operations": "Operations.swift", "home": "Home.swift, Jarvis.swift"}

# id: (uses, offline, hardware, tests, limits, next step)
# tests: K = logic tested automatically in MosKit, A = tested in the app test target, B = compiled and opened only
D = "Auf dem iPhone prüfen"
F = {
    "ski": ("MosBLE, MosFusion, CoreLocation", "ja", "iPhone in der Oberschenkeltasche, für Kantenwinkel zwei Sensoren", "K", "Ohne Schuhsensoren nur Schwünge, Rhythmus und geschätzte Schräglage, keine Kantenwinkel", "Feldtest auf Schnee, Hardware bauen"),
    "skiday": ("MosMap, MosCoachCore", "ja", "Sensoren für den MSI", "K", "MSI erst mit Sensordaten", D),
    "skihistory": ("SwiftData, MosVideo", "ja", "nein", "K", "Läufe im Handy-Modus ohne Kantenwinkel und MSI", D),
    "skicompare": ("MosCore Tracks", "ja", "Sensoren für Technikwerte", "K", "Vergleich nur mit eigenen Abfahrten", D),
    "skicoach": ("MosCoachCore", "ja", "Sensoren", "K", "Feste Regeln, kein Sprachmodell", "Feldtest mit Referenzvideo"),
    "skicrew": ("Bluetooth, Datei", "ja", "zweites iPhone", "B", "Kein Server, Austausch nur von Hand", D),
    "skisetup": ("MosBLE", "ja", "Sensoren", "K", "Kalibrierung nur simuliert geprüft", "Mit echten Sensoren prüfen"),
    "run": ("CoreLocation, AudioHub, MosCore Tracks", "ja", "GPS", "K", "GPS ist im Wald und zwischen Häusern ungenau", "Lauf aufzeichnen"),
    "runplan": ("MosCore Body", "ja", "nein", "K", "Plan ist ein Vorschlag, keine Betreuung", D),
    "strength": ("SwiftData", "ja", "nein", "K", "", D),
    "reps": ("Vision, Kamera", "ja", "Kamera", "K", "Freiwilliges Zeitguthaben, sperrt keine Apps", "20 Liegestütze nachzählen"),
    "pose": ("Vision, Kamera", "ja", "Kamera", "B", "Winkel nur in der Bildebene", D),
    "jump": ("AVFoundation, Vision", "ja", "Kamera mit 120 oder 240 Bildern", "K", "Sprunghöhe aus der Flugzeit, Fehler einige Zentimeter", "Mit Maßband vergleichen"),
    "sportarchive": ("SwiftData, Charts", "ja", "nein", "B", "", D),
    "lab": ("AVAudioEngine, Accelerate", "ja", "Mikrofon", "K", "Pegel in dBFS, kein geeichter Schallpegel", D),
    "monitor": ("AVAudioEngine", "ja", "Kabelkopfhörer empfohlen", "B", "Bluetooth verzögert, kein Hörgerät", "Verzögerung messen"),
    "studio": ("AVAudioEngine", "ja", "Mikrofon", "B", "Nur eigene Stimme", D),
    "memos": ("AVAudioRecorder, Speech", "Aufnahme ja, Text je nach Gerät", "Mikrofon", "B", "Spracherkennung kann über Apple laufen, die App zeigt es an", D),
    "translate": ("Translation (iOS 18), Speech", "nach Sprachdownload", "Mikrofon", "B", "Auf iOS 17 nur eigene Sätze ohne Übersetzer", D),
    "music": ("AVAudioEngine", "ja", "Mikrofon für das Stimmgerät", "K", "", D),
    "homework": ("Vision, EventKit, HomeworkParser", "ja", "Kamera", "K", "Handschrift wird oft falsch gelesen, jeder Eintrag ist vorher änderbar", "Echtes Heft fotografieren"),
    "timetable": ("SwiftData", "ja", "nein", "K", "", D),
    "exams": ("SwiftData, Mitteilungen", "ja", "nein", "A", "", D),
    "grades": ("MosCore School", "ja", "nein", "K", "Gewichtung von Hand", D),
    "reader": ("AVSpeechSynthesizer, PDFKit", "ja", "nein", "K", "Stimme hängt von den geladenen iOS-Stimmen ab", "Im Hintergrund und mit AirPods prüfen"),
    "documents": ("VisionKit, Vision, PDFKit", "ja", "Kamera", "A", "", D),
    "pdf": ("PDFKit", "ja", "nein", "B", "Geschützte PDFs lassen sich nicht ändern", D),
    "cards": ("MosCore School", "ja", "nein", "K", "", D),
    "rhetoric": ("Speech, MosCore", "je nach Gerät", "Mikrofon", "K", "Füllwörter nur, soweit die Erkennung sie schreibt", D),
    "notes": ("SwiftData", "ja", "nein", "A", "", D),
    "bookings": ("MosCore Finance", "ja", "nein", "K", "Keine Verbindung zu Bling oder einer Bank", D),
    "import": ("MosCore Finance", "ja", "nein", "K", "CSV-Spalten werden vorgeschlagen und bestätigt", "Echten Export testen"),
    "report": ("Charts", "ja", "nein", "K", "", D),
    "goals": ("MosCore Finance", "ja", "nein", "K", "", D),
    "accounts": ("SwiftData", "ja", "nein", "A", "Von Hand gepflegt", D),
    "recurring": ("MosCore Finance", "ja", "nein", "K", "", D),
    "markets": ("CoinGecko, Frankfurter", "letzter Stand", "nein", "K", "Aktien nur per Hand oder CSV, kein kostenloser Dienst ohne Schlüssel. Kursalarm nur bei geöffneter App", "Abfragegrenzen beobachten"),
    "paper": ("MosCore Finance", "ja, mit altem Kurs", "nein", "K", "Nur Spielgeld", D),
    "deals": ("SwiftData", "ja", "nein", "K", "Preise werden von Hand eingetragen", D),
    "transit": ("CoreLocation, MapKit, AudioHub", "ja, Suche online", "GPS", "K", "300 Meter sind ein Zielwert. GPS kann ausfallen, Wecker nicht als einzige Sicherung nutzen", "Echte Busfahrt"),
    "maps": ("MapLibre, PMTiles, MapKit", "SkiWelt ja, Weltkarte nein", "GPS", "K", "Österreich-Paket nach dem Laden noch nicht auf einem Gerät geprüft", "Paket laden und offline öffnen"),
    "compass": ("CoreLocation", "ja", "Magnetometer", "K", "Magnete in Hüllen stören", D),
    "flights": ("OpenSky Network", "nein", "nein", "K", "400 Abfragen am Tag, nicht jedes Flugzeug sendet", D),
    "hud": ("CoreLocation, CoreMotion", "ja", "GPS", "K", "Nicht beim Steuern eines Fahrzeugs", D),
    "sensors": ("CoreMotion", "ja", "Bewegungssensoren", "B", "Im Simulator keine Werte", D),
    "vision": ("CoreImage, Vision", "ja", "Kamera", "B", "Kein Wärmebild", D),
    "measure": ("ARKit", "ja", "Kamera", "B", "Ohne LiDAR nur Schätzung", "Mit Maßband vergleichen"),
    "planner": ("MosCore Planner, EventKit", "ja", "nein", "K", "", D),
    "tasks": ("SwiftData, Mitteilungen", "ja", "nein", "A", "", D),
    "routines": ("SwiftData, Mitteilungen", "ja", "nein", "A", "", D),
    "products": ("VisionKit, Open Food Facts", "gespeicherte Produkte", "Kamera", "K", "Angaben von Freiwilligen, bei Allergien zählt die Packung", D),
    "meals": ("SwiftData", "ja", "nein", "A", "", D),
    "wardrobe": ("SwiftData", "ja", "Kamera", "A", "", D),
    "outfits": ("SwiftData", "ja", "nein", "B", "Vorschläge nach festen Regeln", D),
    "care": ("SwiftData", "ja", "nein", "A", "Keine medizinische Beratung", D),
    "posture": ("Vision, Mitteilungen", "ja", "Frontkamera", "B", "Grober Hinweis, keine Diagnose", D),
    "balance": ("SwiftData", "ja", "nein", "B", "", D),
    "browser": ("WebKit, FilterList", "nein", "nein", "A", "Blocker wirkt nur hier, YouTube-Werbung nicht sicher", "Auf echten Seiten prüfen"),
    "vault": ("CryptoKit, Keychain", "ja", "Face ID", "A", "Schlüssel kann nach Wechsel der Signatur verloren gehen, deshalb Backup", "Face ID und neue Signatur prüfen"),
    "alarm": ("CoreMotion, AudioHub", "ja", "Bewegungssensoren", "K", "Nur mit geöffneter App", "Fehlalarme zählen"),
    "privacy": ("iOS-Status", "ja", "nein", "B", "", D),
    "backup": ("CryptoKit, PBKDF2", "ja", "nein", "A", "Ohne Passwort nicht lesbar", "Nach neuer Signatur laden"),
    "contacts": ("tel, sms", "ja", "iPhone zum Telefonieren", "A", "Ruft nie von selbst an", D),
    "reaction": ("CACurrentMediaTime", "ja", "nein", "K", "Verzögerung von Display und Ton ist enthalten", D),
    "aim": ("SwiftUI", "ja", "nein", "B", "", D),
    "memory": ("MosCore Cognitive", "ja", "nein", "K", "", D),
    "attention": ("MosCore Cognitive", "ja", "nein", "K", "", D),
    "periphery": ("SwiftUI", "ja", "nein", "B", "Kein medizinischer Sehtest", D),
    "math": ("MosCore Cognitive", "ja", "nein", "K", "", D),
    "rhythm": ("AudioHub", "ja", "nein", "B", "Bluetooth verzögert den Ton", D),
    "reading": ("SwiftData", "ja", "nein", "B", "Drei Texte und 20 Wörter", "Weitere Texte ergänzen"),
    "shorttraining": ("Charts", "ja", "nein", "B", "", D),
    "terms": ("MosCore Legal, Vision, PDFKit", "ja, Adressen online", "Kamera", "K", "Feste Regeln, keine Rechtsberatung, liest keine fremden Apps", "Echte Verträge prüfen"),
    "deadlines": ("Mitteilungen", "ja", "nein", "K", "Fristen gelten erst nach Bestätigung", D),
    "duties": ("SwiftData", "ja", "nein", "A", "", D),
    "questions": ("SwiftData", "ja", "nein", "A", "", D),
    "talks": ("SwiftData", "ja", "nein", "A", "", D),
    "knowledge": ("SwiftData", "ja", "nein", "B", "Vereinfachte Orientierung", "Glossar jährlich prüfen"),
    "ideas": ("Speech, OrderQueue", "ja", "Mikrofon", "K", "", D),
    "projects": ("BridgeClient", "letzter Stand", "PC", "B", "Nur, was der PC meldet", "Mit laufender Bridge prüfen"),
    "bridge": ("Network, CryptoKit, Node", "Warteschlange", "PC im Heimnetz", "A", "Kein Abgleich im Hintergrund garantiert", "Mit iPhone und PC koppeln"),
    "settings": ("SwiftUI", "ja", "nein", "A", "", D),
    "jarvis": ("MosCore Intents, Speech", "Befehle ja, Sprache je nach Gerät", "Mikrofon", "K", "Feste Befehle, kein freies Sprachmodell", "Mit AirPods prüfen"),
    "automation": ("MosCore Automation", "ja", "nein", "K", "Läuft nur bei geöffneter App oder aktiver Aufzeichnung", D),
}
TESTS = {"K": "AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED", "A": "AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED", "B": "BUILD_VERIFIED, DEVICE_TEST_REQUIRED"}
NOT = [
    ("Homescreen-Widgets", "bräuchten eine App-Extension, gegen die Ein-Target-Regel"),
    ("Systemweite App-Sperren", "FamilyControls ist mit kostenloser Apple-ID nicht erlaubt. Ersatz: freiwilliges Zeitguthaben"),
    ("Systemweiter Werbeblocker", "NetworkExtension ist ausgeschlossen. Ersatz: eigener Browser"),
    ("Push-Nachrichten", "nicht mit kostenloser Apple-ID. Ersatz: lokale Mitteilungen"),
    ("Teilen-Menü anderer Apps", "bräuchte eine Share-Extension. Ersatz: Import, Einfügen, Screenshot"),
    ("Aktienkurse live", "kein geprüfter kostenloser Dienst ohne Schlüssel. Ersatz: Eingabe und CSV"),
]


def build():
    s = CATALOGUE.read_text(encoding="utf-8")
    feats = re.findall(r'\.init\(id: "(\w+)", title: "([^"]+)", detail: "([^"]+)", icon: "[^"]+", module: \.(\w+)', s)
    ids = [f[0] for f in feats]
    if set(ids) != set(F) or len(ids) != len(set(ids)):
        sys.exit(f"catalogue and facts differ: {sorted(set(ids) ^ set(F))}")
    o = ["# Feature-Matrix", "", f"{len(feats)} Funktionen in 12 Sub-Apps. Erzeugt von `tools/feature_matrix.py` aus dem Katalog der App.", "",
         "Der Umsetzungsstatus ist überall IMPLEMENTED, sofern hier nichts anderes steht. BUILD_VERIFIED und AUTOMATED_TEST_VERIFIED gelten für den Stand in [BUILD_STATUS.md](BUILD_STATUS.md).",
         "Keine Funktion ist DEVICE_VERIFIED: Auf einem echten Gerät wurde noch nichts getestet.",
         "Signaturabhängigkeit: Alle Funktionen laufen ohne besondere Berechtigung. Nur beim Tresor hängt der Schlüssel an der Signatur.", ""]
    for n, m in enumerate(dict.fromkeys(f[3] for f in feats), 1):
        o += [f"## {m.capitalize()}", "", f"Code: `ios/Mos/Modules/` {FILES[m]}", "", "| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |", "|" + "---|" * 11]
        for i, t, d, x in feats:
            if x == m:
                u, off, hw, ts, lim, nxt = F[i]
                o.append(f"| {i} | {t} | {d} | {u} | IMPLEMENTED | {TESTS[ts]} | {off} | {hw} | {'Keychain' if i == 'vault' else 'keine'} | {lim or 'keine bekannt'} | {nxt} |")
        o.append("")
    o += ["## UNSUPPORTED_BY_PLATFORM oder bewusst nicht gebaut", "", "| Wunsch | Grund und Ersatz |", "|---|---|"] + [f"| {a} | {b} |" for a, b in NOT] + [""]
    return "\n".join(o)


if __name__ == "__main__":
    text = build()
    if "--check" in sys.argv:
        sys.exit(0 if OUT.exists() and OUT.read_text(encoding="utf-8") == text else "FEATURE_MATRIX.md is old, run tools/feature_matrix.py")
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print(OUT.name, text.count("\n"))
