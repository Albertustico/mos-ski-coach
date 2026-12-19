"""Checks an unsigned Mos.ipa and writes a build report. Works on macOS and Windows, needs only Python.

python tools/verify_ipa.py Mos.ipa [--report BUILD_REPORT.md] [--info key=value ...]
"""
import argparse, hashlib, pathlib, plistlib, struct, sys, zipfile

OFFLINE = ["Maps/skiwelt_base.pmtiles", "Maps/ski_at.pmtiles", "Maps/contours_skiwelt.pmtiles", "Maps/ski_lines_at.json",
           "Glyphs/Noto Sans Regular/0-255.pbf", "Voice/manifest.json", "Fonts/Outfit.ttf", "mos_style.json"]
USAGE = ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSLocationWhenInUseUsageDescription", "NSBluetoothAlwaysUsageDescription",
         "NSSpeechRecognitionUsageDescription", "NSFaceIDUsageDescription", "NSCalendarsFullAccessUsageDescription", "NSMotionUsageDescription",
         "NSLocalNetworkUsageDescription", "NSPhotoLibraryAddUsageDescription"]


def macho(data):
    """Architecture, platform, smallest iOS and whether a signature is inside."""
    magic, cpu = struct.unpack_from("<II", data)
    if magic != 0xFEEDFACF:
        return {"arch": "fat or unknown", "platform": None, "minos": None, "signature": None}
    r = {"arch": "arm64" if cpu == 0x0100000C else hex(cpu), "platform": None, "minos": None, "signature": False}
    count, at = struct.unpack_from("<I", data, 16)[0], 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<II", data, at)
        if cmd == 0x32:  # LC_BUILD_VERSION
            p, m = struct.unpack_from("<II", data, at + 8)
            r["platform"], r["minos"] = p, f"{m >> 16}.{m >> 8 & 255}"
        if cmd == 0x1D:  # LC_CODE_SIGNATURE
            r["signature"] = True
        at += size
    return r


def check(path):
    rows, facts = [], {}
    raw = pathlib.Path(path).read_bytes()
    facts["Größe"], facts["SHA-256"] = f"{len(raw):,} Bytes".replace(",", "."), hashlib.sha256(raw).hexdigest()
    add = lambda name, ok, note="": rows.append((name, bool(ok), str(note)))
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        add("ZIP unbeschädigt", z.testzip() is None)
        app = "Payload/Mos.app/"
        apps = {n.split("/")[1] for n in names if n.startswith("Payload/") and n.count("/") > 1}
        add("Nur Payload/Mos.app", apps == {"Mos.app"} and all(n.startswith("Payload/") for n in names), ", ".join(sorted(apps)))
        info = plistlib.loads(z.read(app + "Info.plist"))
        m = macho(z.read(app + info["CFBundleExecutable"]))
        ids = info.get("CFBundleIdentifier")
        facts.update({"Bundle-ID": ids, "Version": f'{info.get("CFBundleShortVersionString")} ({info.get("CFBundleVersion")})', "Name": info.get("CFBundleDisplayName"),
                      "Xcode": info.get("DTXcode"), "SDK": info.get("DTSDKName")})
        add("Bundle-ID com.mos.skicoach", ids == "com.mos.skicoach", ids)
        add("Name MO'S", info.get("CFBundleDisplayName") == "MO'S")
        add("Programm für arm64", m["arch"] == "arm64", m["arch"])
        add("Gebaut für iOS-Geräte, nicht Simulator", m["platform"] == 2, m["platform"])
        add("Ab iOS 17.0", info.get("MinimumOSVersion") == "17.0", info.get("MinimumOSVersion"))
        add("iPhone und iPad", sorted(info.get("UIDeviceFamily", [])) == [1, 2], info.get("UIDeviceFamily"))
        add("Keine App-Extension", not any(".appex" in n or n.startswith(app + "PlugIns/") for n in names))
        add("Kein Profil und keine Berechtigungsdatei", not any(n.endswith((".mobileprovision", ".entitlements", ".xcent")) for n in names))
        add("App nicht signiert", not any(n.startswith(app + "_CodeSignature/") for n in names), "Sideloadly signiert beim Installieren")
        add("Keine Kontodienste im Info.plist", not any(k in info for k in ("NSExtension", "com.apple.developer", "aps-environment")))
        missing = [k for k in USAGE if not str(info.get(k, "")).strip()]
        add("Texte für alle Berechtigungen", not missing, ", ".join(missing))
        missing = [f for f in OFFLINE if app + f not in names or z.getinfo(app + f).file_size == 0]
        add("Offline-Daten enthalten", not missing, ", ".join(missing))
        add("App-Symbol enthalten", app + "Assets.car" in names and "CFBundleIcons" in info)
        bad = [n for n in names if n.lower().endswith((".env", ".p12", ".pem", ".sqlite", ".store", ".mosbackup"))]
        add("Keine privaten Dateien", not bad, ", ".join(bad))
        add("Hintergrund nur für BLE, Audio, Ort", set(info.get("UIBackgroundModes", [])) == {"bluetooth-central", "audio", "location"})
    return rows, facts


def main():
    p = argparse.ArgumentParser()
    p.add_argument("ipa"); p.add_argument("--report"); p.add_argument("--info", nargs="*", default=[])
    a = p.parse_args()
    rows, facts = check(a.ipa)
    facts.update(i.split("=", 1) for i in a.info)
    text = "# Build-Bericht Mos.ipa\n\n" + "".join(f"- {k}: {v}\n" for k, v in facts.items())
    text += "\n| Prüfung | Ergebnis | Hinweis |\n|---|---|---|\n" + "".join(f"| {n} | {'bestanden' if ok else '**fehlgeschlagen**'} | {h} |\n" for n, ok, h in rows)
    text += "\nDiese Prüfung liest die fertige Datei. Sie ersetzt keinen Test auf einem echten iPhone oder iPad.\n"
    if a.report:
        pathlib.Path(a.report).write_text(text, encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    print(text)
    return 0 if all(ok for _, ok, _ in rows) else 1


if __name__ == "__main__":
    sys.exit(main())
