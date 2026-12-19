"""Writes EINKAUFSLISTE.md: checks every link with Invoke-WebRequest (HEAD) and adds up the prices.

python tools/make_shopping_list.py            check links, write the file
python tools/make_shopping_list.py --offline  use the saved link results
"""
import datetime
import json
import os
import subprocess
import sys
from urllib.parse import quote_plus

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, 'tools', 'link_check.json')
LIMIT = 249.0


def amazon(q):
    return 'Amazon.de: ' + q, 'https://www.amazon.de/s?k=' + quote_plus(q), 'search'


# (name, link title, url, kind) ; kind: product | search
BOARD = [
    ('OpenELAB', 'https://openelab.io/products/adafruit-4516', 'product'),
    ('BerryBase', 'https://www.berrybase.de/adafruit-feather-nrf52840-sense', 'product'),
    ('Kiwi Electronics', 'https://www.kiwi-electronics.com/en/adafruit-feather-nrf52840-sense-10185', 'product'),
    ('The Pi Hut', 'https://thepihut.com/products/adafruit-feather-nrf52840-sense', 'product'),
    ('Adafruit (USA)', 'https://www.adafruit.com/product/4516', 'product'),
]
ITEMS = [
    ('**Adafruit Feather nRF52840 Sense** (PID 4516; IMU LSM6DS3TR-C, BMP280, UF2-Bootloader, JST-PH-Akkubuchse)', BOARD, 2, 47.80, 95.60),
    ('**Adafruit LiPo 3,7 V 400 mAh, JST-PH 2,0** („Lithium Ion Polymer Battery Ideal For Feathers“, PID 3898, ca. 36 × 17 × 7,8 mm)', [
        ('Adafruit 3898 (USA)', 'https://www.adafruit.com/product/3898', 'product'),
        ('BerryBase-Suche', 'https://www.berrybase.de/search?search=adafruit+lipo+400mah', 'search'),
        amazon('Adafruit LiPo 400mAh 3898 Feather')], 2, 7.50, 15.00),
    ('Gehäuse MJF „PA12-HP Nylon“, schwarz, 2 Sätze + 1 Ersatzklappe (14 € + 9 € Versand)', [
        ('JLC3DP', 'https://jlc3dp.com/', 'product')], 1, 23.00, 23.00),
    ('Silikon-Rundschnur 1,5 mm (Dichtung der USB-Klappe)', [amazon('Silikon Rundschnur 1,5 mm')], 1, 6, 6),
    ('2K-Epoxid (z. B. UHU Plus Endfest 300)', [amazon('UHU Plus Endfest 300')], 1, 8, 8),
    ('EPDM-Schaumstoff 1 mm, selbstklebend', [amazon('EPDM Schaumstoff 1 mm selbstklebend')], 1, 4, 4),
    ('Schutzlack Acryl-Conformal-Coating (Spray)', [amazon('Schutzlack Acryl Conformal Coating Spray')], 1, 8, 8),
    ('Sekundenkleber (verbindet die Enden der Dichtschnur)', [amazon('Sekundenkleber')], 1, 4, 4),
    ('Micro-USB-**Daten**kabel (nicht nur Ladekabel), flacher Stecker bevorzugt', [amazon('Micro USB Datenkabel flacher Stecker')], 2, 3, 6),
    ('Versand Elektronik', [], 1, 5, 5),
]


def check(urls):
    """HEAD request per link, as Windows PowerShell does it. Returns {url: status or error}."""
    script = """
$ProgressPreference='SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol='Tls12'
foreach($u in ($input | ForEach-Object { $_ })) {
  try { $c=[int](Invoke-WebRequest -Uri $u -Method Head -MaximumRedirection 5 -UseBasicParsing -TimeoutSec 25 -UserAgent 'Mozilla/5.0').StatusCode }
  catch { $c=0; if($_.Exception.Response){ $c=[int]$_.Exception.Response.StatusCode } }
  "$c $u"
}"""
    r = subprocess.run(['powershell.exe', '-NoProfile', '-Command', script], input='\n'.join(urls) + '\n',
                       capture_output=True, text=True)
    out = {}
    for line in r.stdout.splitlines():
        code, _, url = line.strip().partition(' ')
        if url:
            out[url] = int(code)
    return out


def euro(v):
    return f'{v:.2f}'.replace('.', ',') + ' €'


def main():
    urls = [l[1] for i in ITEMS for l in i[1]]
    if '--offline' in sys.argv and os.path.exists(CACHE):
        saved = json.load(open(CACHE, encoding='utf-8'))
    else:
        saved = {'date': datetime.date.today().strftime('%d.%m.%Y'), 'status': check(urls)}
        json.dump(saved, open(CACHE, 'w', encoding='utf-8'), indent=1)
    missing = [u for u in urls if u not in saved['status']]
    if missing:
        sys.exit(f'no link result for {missing}; run without --offline')

    def link(l):
        code = saved['status'][l[1]]
        if l[2] == 'search':
            state = 'Suchlink (nicht prüfbar)'
        elif code == 200:
            state = '✔ geprüft (HTTP 200)'
        else:
            state = f'⚠ nicht bestätigt (HTTP {code})' if code else '⚠ nicht erreichbar'
        return f'[{l[0]}]({l[1]}) {state}'

    rows = []
    total = 0.0
    for n, (name, links, count, each, sum_) in enumerate(ITEMS, 1):
        assert abs(count * each - sum_) < 0.005, name
        total += sum_
        rows.append(f'| {n} | {name} | {"<br>".join(map(link, links)) or "–"} | {count} | {euro(each)} | {euro(sum_)} |')
    at_berrybase = total - 2 * 47.80 + 2 * 39.90
    assert total < LIMIT
    text = f'''# Einkaufsliste – Mo's Ski Coach

Preise sind ca.-Werte (Stand Dez. 2026). Prüfe sie vor dem Kauf live. Links geprüft am {saved['date']}.

> ⚠ **Das Board ist knapp.** Am 19.12.2026 war der Feather nRF52840 Sense bei BerryBase, Kiwi Electronics, The Pi Hut und
> Adafruit **ausverkauft**. Nur OpenELAB zeigte ihn als lieferbar. Darum steht OpenELAB oben, und die Summe rechnet mit
> dessen Preis. Kläre **zuerst**, ob du 2 Boards bekommst, und bestelle erst danach den Rest.
> Ich habe den Shop nicht getestet: Sieh dir Lieferzeit, Versandkosten und Rückgabe vor dem Kauf an.

| # | Teil | Link | Menge | ca. Einzelpreis | ca. Summe |
|---|---|---|---|---|---|
{chr(10).join(rows)}

## Gesamtsumme

- **Summe: ca. {euro(total)}**
- **Abstand zu 249 €: ca. {euro(LIMIT - total)}**
- Ist das Board bei BerryBase wieder da (39,90 €), sind es ca. {euro(at_berrybase)}.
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
'''
    open(os.path.join(ROOT, 'EINKAUFSLISTE.md'), 'w', encoding='utf-8', newline='\n').write(text)
    for u in urls:
        print(saved['status'][u], u)
    print(f'SHOPPING LIST OK: {total:.2f} EUR, {LIMIT - total:.2f} EUR below the limit')


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
