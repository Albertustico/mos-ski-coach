# Projektstand

Stand 20.12.2026. Zahlen zum Build stehen in [BUILD_STATUS.md](BUILD_STATUS.md), zu den Tests in [TEST_REPORT.md](TEST_REPORT.md).

- Die App MO'S mit zwölf Sub-Apps und JARVIS ist geschrieben, gebaut und im Simulator getestet.
- `dist/Mos.ipa` ist geprüft, aber noch auf keinem Gerät installiert.
- Branch `claude/mos-suite`, Pull Request 1 als Entwurf. `main` enthält die eigenständige Ski-App.
- Die eigenständige Ski-App wird getrennt auf `claude/ski-phone` weitergeführt. Diesen Branch hier nicht anfassen.
- Beide Apps haben dieselbe Bundle-ID. Offene Entscheidung, siehe [REMAINING_WORK.md](REMAINING_WORK.md).
- Sicherung des Stands davor: lokaler Tag `backup/pre-suite-2026-12-19` und eine Bundle-Datei neben dem Projektordner.

## Nächster Schritt
Kennung entscheiden, dann installieren und [DEVICE_TEST_CHECKLIST.md](DEVICE_TEST_CHECKLIST.md) abarbeiten. Gefundene Fehler auf demselben Branch beheben.
