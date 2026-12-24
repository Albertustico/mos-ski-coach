# Einkaufsliste – Mo's Ski Coach

> **Historisch.** Diese Liste gilt für die frühere Hardware (Adafruit Feather, UF2) und nicht für den M5StickC PLUS2. Aktuell: [tools/bench/BENCH.md](tools/bench/BENCH.md).

Preise sind ca.-Werte (Stand Dez. 2026). Prüfe sie vor dem Kauf live. Links geprüft am 19.12.2026.

> ⚠ **Das Board ist knapp.** Am 19.12.2026 war der Feather nRF52840 Sense bei BerryBase, Kiwi Electronics, The Pi Hut und
> Adafruit **ausverkauft**. Nur OpenELAB zeigte ihn als lieferbar. Darum steht OpenELAB oben, und die Summe rechnet mit
> dessen Preis. Kläre **zuerst**, ob du 2 Boards bekommst, und bestelle erst danach den Rest.
> Ich habe den Shop nicht getestet: Sieh dir Lieferzeit, Versandkosten und Rückgabe vor dem Kauf an.

| # | Teil | Link | Menge | ca. Einzelpreis | ca. Summe |
|---|---|---|---|---|---|
| 1 | **Adafruit Feather nRF52840 Sense** (PID 4516; IMU LSM6DS3TR-C, BMP280, UF2-Bootloader, JST-PH-Akkubuchse) | [OpenELAB](https://openelab.io/products/adafruit-4516) ✔ geprüft (HTTP 200)<br>[BerryBase](https://www.berrybase.de/adafruit-feather-nrf52840-sense) ✔ geprüft (HTTP 200)<br>[Kiwi Electronics](https://www.kiwi-electronics.com/en/adafruit-feather-nrf52840-sense-10185) ✔ geprüft (HTTP 200)<br>[The Pi Hut](https://thepihut.com/products/adafruit-feather-nrf52840-sense) ✔ geprüft (HTTP 200)<br>[Adafruit (USA)](https://www.adafruit.com/product/4516) ✔ geprüft (HTTP 200) | 2 | 47,80 € | 95,60 € |
| 2 | **Adafruit LiPo 3,7 V 400 mAh, JST-PH 2,0** („Lithium Ion Polymer Battery Ideal For Feathers“, PID 3898, ca. 36 × 17 × 7,8 mm) | [Adafruit 3898 (USA)](https://www.adafruit.com/product/3898) ✔ geprüft (HTTP 200)<br>[BerryBase-Suche](https://www.berrybase.de/search?search=adafruit+lipo+400mah) Suchlink (nicht prüfbar)<br>[Amazon.de: Adafruit LiPo 400mAh 3898 Feather](https://www.amazon.de/s?k=Adafruit+LiPo+400mAh+3898+Feather) Suchlink (nicht prüfbar) | 2 | 7,50 € | 15,00 € |
| 3 | Gehäuse MJF „PA12-HP Nylon“, schwarz, 2 Sätze + 1 Ersatzklappe (14 € + 9 € Versand) | [JLC3DP](https://jlc3dp.com/) ✔ geprüft (HTTP 200) | 1 | 23,00 € | 23,00 € |
| 4 | Silikon-Rundschnur 1,5 mm (Dichtung der USB-Klappe) | [Amazon.de: Silikon Rundschnur 1,5 mm](https://www.amazon.de/s?k=Silikon+Rundschnur+1%2C5+mm) Suchlink (nicht prüfbar) | 1 | 6,00 € | 6,00 € |
| 5 | 2K-Epoxid (z. B. UHU Plus Endfest 300) | [Amazon.de: UHU Plus Endfest 300](https://www.amazon.de/s?k=UHU+Plus+Endfest+300) Suchlink (nicht prüfbar) | 1 | 8,00 € | 8,00 € |
| 6 | EPDM-Schaumstoff 1 mm, selbstklebend | [Amazon.de: EPDM Schaumstoff 1 mm selbstklebend](https://www.amazon.de/s?k=EPDM+Schaumstoff+1+mm+selbstklebend) Suchlink (nicht prüfbar) | 1 | 4,00 € | 4,00 € |
| 7 | Schutzlack Acryl-Conformal-Coating (Spray) | [Amazon.de: Schutzlack Acryl Conformal Coating Spray](https://www.amazon.de/s?k=Schutzlack+Acryl+Conformal+Coating+Spray) Suchlink (nicht prüfbar) | 1 | 8,00 € | 8,00 € |
| 8 | Sekundenkleber (verbindet die Enden der Dichtschnur) | [Amazon.de: Sekundenkleber](https://www.amazon.de/s?k=Sekundenkleber) Suchlink (nicht prüfbar) | 1 | 4,00 € | 4,00 € |
| 9 | Micro-USB-**Daten**kabel (nicht nur Ladekabel), flacher Stecker bevorzugt | [Amazon.de: Micro USB Datenkabel flacher Stecker](https://www.amazon.de/s?k=Micro+USB+Datenkabel+flacher+Stecker) Suchlink (nicht prüfbar) | 2 | 3,00 € | 6,00 € |
| 10 | Versand Elektronik | – | 1 | 5,00 € | 5,00 € |

## Gesamtsumme

- **Summe: ca. 174,60 €**
- **Abstand zu 249 €: ca. 74,40 €**
- Ist das Board bei BerryBase wieder da (39,90 €), sind es ca. 158,80 €.
- Nicht enthalten: höhere Versandkosten einzelner Shops sowie Zoll und Steuer bei Bestellung in den USA oder in China.

## Vor dem Bestellen lesen

- **Der Feather nRF52840 Sense hat eine Micro-USB-Buchse, kein USB-C. Das ist bewusst so, weil nur dieses Board ohne Löten per JST-Akkustecker nutzbar ist.**
- **Gehäusetiefe 28,0 mm (statt 25,0 mm), damit der 7,8 mm dicke 400-mAh-Akku plus Schaumstoff ohne Quetschen hineinpasst.**
- **Akku-Polung:** Der JST-Stecker muss zur Feather-Buchse passen. Kaufe den Original-Adafruit-Akku. No-Name-Akkus gibt es mit vertauschter Polung, und das zerstört das Board. Vergleiche vor dem Einstecken immer Rot mit dem Plus-Zeichen am Board.
- **Akku-Bezug:** Bei BerryBase fand die Suche am 19.12.2026 diesen Akku nicht. Adafruit hatte ihn auf Lager (6,95 $, Versand aus den USA).
- **Laden:** Nur bei über 0 °C laden, also in der Unterkunft. Der Lader hat keinen Akku-Thermistor.
- **Erst messen, dann zweiter Satz:** Miss nach der Lieferung das echte Board, den Akku und den USB-Stecker-Überzug mit dem Messschieber und gleiche die Werte mit `cad/mos_capsule.scad` ab. Drucke zuerst **einen** Prototypsatz, teste ihn am echten 45-mm-Powerstrap und bestelle erst dann den zweiten. Zwei Druckaufträge kosten zweimal Versand (ca. 9 € mehr).

## JLC3DP: Angaben beim Hochladen

| Feld | Wert |
|---|---|
| Verfahren / Material | HP Multi Jet Fusion (MJF), „PA12-HP Nylon“ |
| Farbe | Schwarz |
| Einheit | mm |
| `cad/out/bottom.stl` | insgesamt 2 (Prototyp: 1) |
| `cad/out/top.stl` | insgesamt 2 (Prototyp: 1) |
| `cad/out/usb_flap.stl` | insgesamt 3 (Prototyp: 1) |
