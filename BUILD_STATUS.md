# Build-Stand

| Punkt | Wert |
|---|---|
| Repository | https://github.com/Albertustico/mos-ski-coach (öffentlich) |
| Branch | `claude/mos-suite`, Pull Request 1 als Entwurf |
| Commit der App | `5023209` |
| Cloud-Build | [50554585948](https://github.com/Albertustico/mos-ski-coach/actions/runs/50554585948), alle drei Jobs grün |
| Simulator-Bilder | [50554585233](https://github.com/Albertustico/mos-ski-coach/actions/runs/50554585233) |
| Download | https://github.com/Albertustico/mos-ski-coach/releases/tag/mos-suite-1 |
| Datei | `dist/Mos.ipa`, 37.609.358 Bytes (37,6 MB), unsigniert, arm64, iPhone und iPad ab iOS 17.0 |
| SHA-256 | `367247b4580ab65e08570bc3dd4f5310c7ee2fc77acf1cdfdf6e31f27deb43c0` |
| Dateiprüfung | 17 von 17 bestanden (`tools/verify_ipa.py`) |
| Installation auf einem Gerät | **nicht ausgeführt** |

## Definition of Done aus dem Auftrag
| Stufe | Stand |
|---|---|
| Build Complete | erreicht |
| Software Feature Complete | erreicht im Rahmen der Grenzen in FEATURE_MATRIX.md und REMAINING_WORK.md |
| Device Verified | offen |
| Hardware Verified | offen, Sensoren sind nicht gebaut |

## Verlauf
| Lauf | Ergebnis | Ursache und Lösung |
|---|---|---|
| 50526124393 | rot | acht Compilerfehler, behoben |
| 50526444124 | grün | erste IPA der Suite |
| 50546232373 | IPA grün, ein Bedienungstest rot | Test erwartete in Explore eine Liste, die es dort nicht gibt. Test korrigiert |
| 50548243337 | IPA grün, Tests rot | derselbe Test, dazu ein zu großer Ausdruck in einem neuen Test. Beides behoben |
| 50550652388 | grün | erste vollständig grüne Fassung |
| 50554585948 | grün | eigene Kennung `com.mos.suite`, ausgeliefert |
