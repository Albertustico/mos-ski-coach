# Datenquellen und Lizenzen

Alle Dienste sind kostenlos und ohne Schlüssel. Geprüft am 19.12.2026 mit einer echten Abfrage. Ohne Netz zeigt die App den letzten Stand mit Datum oder sagt, dass nichts da ist.

| Quelle | Wofür | Übertragen wird | Grenzen und Lizenz |
|---|---|---|---|
| [The OpenSky Network](https://openskynetwork.github.io/opensky-api/rest.html) | Flugzeugradar | Kartenausschnitt | 400 Abfragen am Tag, 10 Sekunden Auflösung, nur private und nicht kommerzielle Nutzung |
| [CoinGecko](https://docs.coingecko.com/docs/keyless-public-api) | Kryptokurse | Name der Währung | wenige Abfragen pro Minute, Nennung der Quelle nötig |
| [Frankfurter](https://frankfurter.dev) (Kurse der EZB) | Wechselkurse | Währungen | ein Kurs pro Werktag |
| [Open Food Facts](https://openfoodfacts.github.io/openfoodfacts-server/api) und Open Beauty Facts | Produktscanner | Barcode | Lizenz ODbL, Angaben von Freiwilligen |
| OpenStreetMap | Offline-Karten | nichts, Download von GitHub | Lizenz ODbL, „© OpenStreetMap-Mitwirkende“ steht auf der Karte |
| Apple Karten | Weltkarte, 3D, Suche | Ausschnitt und Suchtext | Bedingungen von Apple, nur online |
| Apple Spracherkennung | JARVIS, Memos | Ton, falls das iPhone die Sprache nicht selbst erkennt | die App zeigt, welcher Weg gilt |
| [EasyList, EasyPrivacy, EasyList Germany](https://easylist.to/pages/licence.html) | Browser, nur wenn du sie lädst | nichts | GPLv3 oder CC BY-SA 3.0, nicht in der App enthalten |
| DuckDuckGo | Suche im Browser | Suchtext | lässt sich umgehen, indem du Adressen eingibst |

## In der App enthalten
- Grundliste des Werbeblockers: eigene Zusammenstellung bekannter Werbe- und Trackingserver.
- Schrift Outfit: SIL Open Font License. Kartenschrift Noto Sans: SIL Open Font License.
- MapLibre Native: BSD-2-Clause. Deutsche Skiansagen: aus `audio/`, siehe dort.
- Lesetexte, Glossar und Übungen: selbst geschrieben.

## Nicht verwendet
- Bling: keine öffentliche Schnittstelle. Es geht nur ein CSV-Import, den du selbst auslöst.
- Aktienkurse: Stooq verlangt seit 2026 einen Schlüssel ([Hinweis](https://github.com/pydata/pandas-datareader/issues/1012)). Kurse kommen von Hand oder aus CSV.
