"""Generate the German voice pack (edge-tts + FFmpeg).

python audio/gen_audio.py [--voice de-DE-KillianNeural] [--check-only]
Output: ios/Mos/Resources/Voice/*.m4a + manifest.json, report in audio/out/report.json
"""
from __future__ import annotations

import argparse
import asyncio
import json
import re
import subprocess
import sys
import tempfile
import unicodedata
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
VOICE_DIR = HERE.parent / "ios" / "Mos" / "Resources" / "Voice"
OUT = HERE / "out"
RATE, PITCH = "-4%", "-2Hz"
TARGET, TOL = -16.0, 1.5
RUN_MAX_S, PACK_MAX_MB = 3.5, 15

ONES = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
        "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
TENS = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]


def number_word(n: int) -> str:
    if n >= 100:
        return "einhundert" + (number_word(n - 100) if n > 100 else "")
    if n < 20:
        return ONES[n]
    t, o = divmod(n, 10)
    return TENS[t] if o == 0 else ("ein" if o == 1 else ONES[o]) + "und" + TENS[t]


def slug(text: str) -> str:
    s = text.lower()
    for a, b in (("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")):
        s = s.replace(a, b)
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "_", s).strip("_")[:48]


def plan(doc):
    """Return ({clip id: spoken text}, manifest)."""
    clips = {f"num_{n:03d}": number_word(n) for n in range(161)}

    def word(text):
        cid = "w_" + slug(text)
        clips[cid] = text
        return cid

    for w in doc["words"]:
        word(w)
    focus = {k: word(v) for k, v in doc["focus"].items()}
    phrases = {}
    for p in doc["phrases"]:
        parts = []
        for i, s in enumerate(p["segments"]):
            if "clip" in s:  # reuse a clip of another phrase
                parts.append(s)
            elif "text" in s:
                cid = p["id"] if len(p["segments"]) == 1 else f"{p['id']}_{i}"
                clips[cid] = s["text"]
                parts.append({"clip": cid})
            elif s["slot"] == "side":
                parts.append({"slot": "side", "left": word(s["left"]), "right": word(s["right"])})
            else:
                parts.append({"slot": s["slot"]})
        phrases[p["id"]] = {"category": p["category"], "text": p["text"], "segments": parts}
    return clips, {"version": 1, "focus": focus, "phrases": phrases}


def ff(*args):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", *map(str, args)], capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    if r.returncode:
        raise RuntimeError(r.stderr[-600:])
    return r.stderr


def duration(path) -> float:
    return float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                                 str(path)], capture_output=True, text=True, check=True).stdout)


def lufs(path) -> float:
    """Integrated loudness. Clips are looped 8x because EBU R128 needs 400 ms blocks."""
    err = ff("-stream_loop", 7, "-i", path, "-af", "ebur128", "-f", "null", "-")
    return float(re.findall(r"I:\s+(-?[\d.]+) LUFS", err)[-1])


LN = "loudnorm=I=-16:TP=-1.5:LRA=11"


def process(raw: Path, dst: Path):
    with tempfile.TemporaryDirectory() as td:
        trim, wav = Path(td) / "t.wav", Path(td) / "n.wav"
        sr = "silenceremove=start_periods=1:start_threshold=-50dB"
        ff("-y", "-i", raw, "-af", f"{sr},areverse,{sr},areverse,apad=pad_dur=0.02", "-ac", 1, "-ar", 44100, trim)
        # pass 1: measure (looped), pass 2: apply
        m = json.loads(re.findall(r"\{[^{}]+\}", ff("-stream_loop", 7, "-i", trim, "-af", LN + ":print_format=json",
                                                     "-f", "null", "-"))[-1])
        ff("-y", "-i", trim, "-af",
           f"{LN}:linear=true:measured_I={m['input_i']}:measured_TP={m['input_tp']}:measured_LRA={m['input_lra']}"
           f":measured_thresh={m['input_thresh']}:offset={m['target_offset']}", "-ar", 44100, wav)
        gain = 0.0
        for _ in range(5):  # very short clips need a small extra correction
            ff("-y", "-i", wav, "-af", f"volume={gain:.2f}dB,alimiter=limit=0.84:level=false,adelay=150",
               "-ac", 1, "-ar", 44100, "-c:a", "aac", "-b:a", "64k", "-movflags", "+faststart", dst)
            err = TARGET - lufs(dst)
            if abs(err) <= 0.7:
                break
            gain += err


async def synth(clips, voice, raw_dir):
    import edge_tts

    sem = asyncio.Semaphore(6)

    async def one(cid, text):
        dst = raw_dir / f"{cid}.mp3"
        if dst.exists() and dst.stat().st_size > 0:
            return
        async with sem:
            for attempt in range(4):
                try:
                    await edge_tts.Communicate(text, voice, rate=RATE, pitch=PITCH).save(str(dst))
                    return
                except Exception:
                    dst.unlink(missing_ok=True)
                    if attempt == 3:
                        raise
                    await asyncio.sleep(2 ** attempt)

    await asyncio.gather(*(one(c, t) for c, t in clips.items()))


def check(clips, manifest) -> bool:
    files = {c: VOICE_DIR / f"{c}.m4a" for c in clips}
    missing = [c for c, f in files.items() if not f.exists()]
    if missing:
        print("missing clips:", missing)
        return False
    with ThreadPoolExecutor(8) as ex:
        dur = dict(zip(files, ex.map(duration, files.values())))
        loud = dict(zip(files, ex.map(lufs, files.values())))
    bad_loud = {c: v for c, v in loud.items() if abs(v - TARGET) > TOL}
    longest_num = max(d for c, d in dur.items() if c.startswith("num_"))
    run_len, too_long = {}, {}
    for pid, p in manifest["phrases"].items():
        total = 0.0
        for s in p["segments"]:
            if "clip" in s:
                total += dur[s["clip"]]
            elif s["slot"] == "side":
                total += max(dur[s["left"]], dur[s["right"]])
            elif s["slot"] == "focus":
                total += max(dur[c] for c in manifest["focus"].values())
            else:  # worst realistic number: jumps up to 3.0 s air time, angles and counts up to 89
                top = 31 if pid == "jump" else 90
                total += max(dur[f"num_{n:03d}"] for n in range(top))
        run_len[pid] = round(total, 2)
        if p["category"] == "run" and total > RUN_MAX_S:
            too_long[pid] = round(total, 2)
    mb = sum(f.stat().st_size for f in VOICE_DIR.glob("*.m4a")) / 1e6
    numbers = all(f"num_{n:03d}" in files for n in range(161))
    report = {"clips": len(files), "size_mb": round(mb, 2), "lufs_min": min(loud.values()), "lufs_max": max(loud.values()),
              "lufs_out_of_range": bad_loud, "numbers_0_160": numbers, "longest_number_s": round(longest_num, 2),
              "phrase_seconds": run_len, "run_too_long": too_long}
    OUT.mkdir(exist_ok=True)
    (OUT / "report.json").write_text(json.dumps(report, indent=1, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report, indent=1, ensure_ascii=False))
    return not bad_loud and not too_long and numbers and mb < PACK_MAX_MB


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--voice", default="de-DE-ConradNeural")
    ap.add_argument("--check-only", action="store_true")
    ap.add_argument("--new-only", action="store_true", help="keep the clips that exist, make only the missing ones")
    a = ap.parse_args()
    clips, manifest = plan(json.loads((HERE / "phrases_de.json").read_text(encoding="utf-8")))
    VOICE_DIR.mkdir(parents=True, exist_ok=True)
    if not a.check_only:
        todo = {c: t for c, t in clips.items() if not (a.new_only and (VOICE_DIR / f"{c}.m4a").exists())}
        raw = OUT / "raw" / a.voice
        raw.mkdir(parents=True, exist_ok=True)
        try:
            asyncio.run(synth(todo, a.voice, raw))
        except Exception as e:
            print(f"edge-tts failed: {e}\nWriting an empty manifest, the app then uses AVSpeechSynthesizer.")
            manifest["phrases"] = {}
            (VOICE_DIR / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            return 2
        with ThreadPoolExecutor(8) as ex:
            list(ex.map(lambda c: process(raw / f"{c}.mp3", VOICE_DIR / f"{c}.m4a"), todo))
        for f in VOICE_DIR.glob("*.m4a"):
            if f.stem not in clips:
                f.unlink()
        (VOICE_DIR / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1), encoding="utf-8")
    ok = check(clips, manifest)
    print("AUDIO OK" if ok else "AUDIO FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
