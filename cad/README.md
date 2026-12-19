# Gehäuse

`mos_capsule.scad` ist das Modell, `export.ps1` erzeugt die STL-Dateien in `out/` und prüft sie mit `validate_cad.py`.

## Vor dem Druck messen

Miss die echten Teile mit dem Messschieber und vergleiche:

| Messen | Im Modell eingeplant | Parameter |
|---|---|---|
| Akku: Dicke an der dicksten Stelle | 7,8 mm | `batt_t` |
| Board: Dicke mit Bauteilen und Buchsen | 7,2 mm | `board_t` |
| Fach: Breite für Board und Akku | 28 mm | `cav_x` |
| Micro-USB-Stecker: Überzug (Breite × Höhe) | muss durch 13,0 × 8,0 mm passen | `usb_w`, `usb_h` |
| Powerstrap: Breite × Dicke | 45 × 5 mm | `strap_w`, `strap_t` |

Sind Akku und Board zusammen dicker als 15,0 mm, passt der Deckel nicht ohne Druck. Dann `depth` und `cav_z1` um die Differenz erhöhen und neu exportieren:

```powershell
powershell -ExecutionPolicy Bypass -File cad\export.ps1
```

Die Außenmaße sind 36 × 74 × 28,0 mm.
