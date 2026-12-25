#!/usr/bin/env python3
"""Runs a build in the background and names the compiler process that hangs.

    watch_build.py start LOG COMMAND...   starts the build and its watcher, returns at once
    watch_build.py wait MINUTES           shows the state until the build ends or the time is over
    watch_build.py result MINUTES         waits a last time, stops a build that still runs, exits with its status
    watch_build.py explain                repeats the stopped compiler calls phase by phase

The files are in build/: watch.txt (every 30 s), compile-times.txt, and hang/ with a sample of each stopped compiler
and its arguments. The build runs in the background so that the workflow can upload these files while it runs.
"""
import collections, json, os, re, shlex, signal, subprocess, sys, threading, time
from pathlib import Path

BUILD = Path("build")
STATE, HANG = BUILD / "watch-state.json", BUILD / "hang"
WATCH, TIMES, RESULT = BUILD / "watch.txt", BUILD / "compile-times.txt", BUILD / "watch-result.txt"
STEP = float(os.environ.get("WATCH_STEP", 5))               # seconds between two looks at the processes
SAMPLE_AT = float(os.environ.get("WATCH_SAMPLE", 180))      # first sample of a slow compiler
STOP_AT = float(os.environ.get("WATCH_STOP", 480))          # second sample, then stop it
MIN_FREE = float(os.environ.get("WATCH_MIN_FREE", 6))       # percent of free memory, below it the largest compiler is stopped
PHASE_LIMIT = float(os.environ.get("WATCH_PHASE", 150))     # seconds for each phase in `explain`


def output(*command, timeout=20):
    try:
        return subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=timeout).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def arguments(command):
    """The arguments of a process, with response files written out, because they are deleted when the process ends."""
    try:
        words = shlex.split(command)
    except ValueError:
        words = command.split()
    result = []
    for word in words:
        if word.startswith("@") and os.path.isfile(word[1:]):
            result += shlex.split(Path(word[1:]).read_text(errors="replace"))
        else:
            result.append(word)
    return result


def label(args):
    files = [os.path.basename(args[i + 1]) for i, a in enumerate(args[:-1]) if a == "-primary-file"]
    module = args[args.index("-module-name") + 1] if "-module-name" in args[:-1] else "?"
    kind = ",".join(files) or ("whole module" if "-c" in args else "module interface")
    return f"{module}/{kind}"


def seconds(etime):
    days, _, clock = etime.rpartition("-")
    total = 0.0
    for part in clock.split(":"):
        total = total * 60 + float(part)
    return total + (int(days) * 86400 if days else 0)


def compilers():
    """pid, age in seconds, resident megabytes and command of every running Swift compiler."""
    for line in output("ps", "-axww", "-o", "pid=,etime=,rss=,command=").splitlines():
        parts = line.split(None, 3)
        if len(parts) == 4 and re.match(r"\S*swift-frontend\s", parts[3] + " "):
            yield int(parts[0]), seconds(parts[1]), int(parts[2]) // 1024, parts[3]


def free_memory():
    found = re.search(r"free percentage:\s*(\d+)", output("memory_pressure", "-Q"))
    return float(found[1]) if found else None


def note(text):
    with WATCH.open("a") as f:
        f.write(f"{time.strftime('%H:%M:%S')} {text}\n")


def take_sample(pid, name, number):
    path = HANG / f"{name}-sample{number}.txt"
    output("sample", str(pid), "5", "-file", str(path), timeout=60)
    if not path.exists():
        output("sudo", "-n", "sample", str(pid), "5", "-file", str(path), timeout=60)
        output("sudo", "-n", "chmod", "a+r", str(path))


def stop(pid):
    """SIGABRT first: the compiler then writes into the log which function or expression it is working on."""
    for number, grace in ((signal.SIGABRT, 15), (signal.SIGKILL, 0)):
        try:
            os.kill(pid, number)
            end = time.monotonic() + grace
            while time.monotonic() < end:
                time.sleep(0.5)
                os.kill(pid, 0)
        except ProcessLookupError:
            return


def write_times(seen):
    rows = sorted(seen.values(), key=lambda o: -o["age"])
    TIMES.write_text("".join(f"{o['age']:6.0f} s {o['size']:6} MB  {o['name']}\n" for o in rows))


def watch(log, command):
    seen, sampled, stopped, last = {}, set(), set(), 0.0
    with open(log, "wb") as f:
        build = subprocess.Popen(command, stdout=f, stderr=subprocess.STDOUT)
        while build.poll() is None:
            time.sleep(STEP)
            running = []
            for pid, age, size, text in compilers():
                if pid not in seen:
                    args = arguments(text)
                    seen[pid] = {"name": label(args), "args": args, "age": 0, "size": 0}
                one = seen[pid]
                one["age"], one["size"] = max(one["age"], age), max(one["size"], size)
                running.append((pid, one, size))
            free = free_memory()
            starved = free is not None and free < MIN_FREE
            largest = max(running, key=lambda r: r[2])[0] if running else None
            for pid, one, size in running:
                name = re.sub(r"[^A-Za-z0-9]+", "-", one["name"])[:80]
                if one["age"] > SAMPLE_AT and pid not in sampled:
                    sampled.add(pid)
                    note(f"SLOW {one['name']}: {one['age']:.0f} s, {size} MB, sample taken")
                    take_sample(pid, name, 1)
                if pid not in stopped and (one["age"] > STOP_AT or (starved and pid == largest)):
                    stopped.add(pid)
                    why = f"longer than {STOP_AT:.0f} s" if one["age"] > STOP_AT else f"only {free:.0f} % memory free"
                    # the arguments first: the sample may be the last thing a starved machine does
                    (HANG / f"{name}.json").write_text(json.dumps(one["args"]))
                    note(f"STOPPED {one['name']}: {why}, {one['age']:.0f} s, {size} MB")
                    take_sample(pid, name, 2)
                    stop(pid)
            if time.monotonic() - last >= 30:
                last = time.monotonic()
                slow = sorted(running, key=lambda r: -r[1]["age"])[:4]
                note(f"free memory {'?' if free is None else f'{free:.0f} %'}, load {os.getloadavg()[0]:.0f}, {len(running)} compilers"
                     + "".join(f" | {o['name']} {o['age']:.0f} s {s} MB" for _, o, s in slow))
                write_times(seen)
    write_times(seen)
    note(f"build ended with status {build.returncode}")
    RESULT.write_text(str(build.returncode))


def start(log, command):
    HANG.mkdir(parents=True, exist_ok=True)
    for old in (RESULT, WATCH, TIMES):
        old.unlink(missing_ok=True)
    WATCH.touch()
    with open(BUILD / "watcher.log", "wb") as f:
        child = subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "watch", log, *command], stdin=subprocess.DEVNULL,
                                 stdout=f, stderr=subprocess.STDOUT, start_new_session=True)
    STATE.write_text(json.dumps({"pid": child.pid}))


def alive():
    try:
        os.kill(json.loads(STATE.read_text())["pid"], 0)
        return True
    except (OSError, ValueError):
        return False


def wait(minutes):
    """Prints new lines of watch.txt. True if the build has ended."""
    end = time.monotonic() + minutes * 60
    if RESULT.exists():
        return True
    with WATCH.open() as f:
        while True:
            done = RESULT.exists() or not alive()
            print(f.read(), end="", flush=True)
            if done or time.monotonic() > end:
                return done
            time.sleep(min(STEP, 5))


def result(minutes):
    if not wait(minutes):
        note("STOPPED the whole build, the time is over")
        os.killpg(json.loads(STATE.read_text())["pid"], signal.SIGKILL)
        for pid, *_ in compilers():         # only for the build machine: nothing else compiles there
            os.kill(pid, signal.SIGKILL)
    print(TIMES.read_text()[:3000] if TIMES.exists() else "no compiler seen")
    print("".join(line for line in WATCH.read_text().splitlines(True) if "SLOW" in line or "STOPPED" in line))
    if not RESULT.exists():
        return 1
    status = int(RESULT.read_text())
    return status if 0 <= status < 256 else 1


# outputs that belong to the real build and must not be written again
WITH_VALUE = re.compile(r"-(o|emit-.*-path|serialize-diagnostics-path|index-.*-path|supplementary-output-file-map|output-filelist"
                        r"|index-unit-output-path-filelist|num-threads|save-optimization-record-path|const-gather-protocols-file)$")
MODES = {"-c", "-emit-module", "-parseable-output", "-index-system-modules", "-serialize-debugging-options"}


def plain(args):
    kept, skip = [], False
    for arg in args:
        if skip:
            skip = False
        elif WITH_VALUE.match(arg):
            skip = True
        elif arg not in MODES:
            kept.append(arg)
    return kept


def phase(command, limit, keep):
    """Runs one phase. Returns the status, None if the time was over, and the last lines."""
    lines = collections.deque(maxlen=keep)
    process = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    timer = threading.Timer(limit, stop, [process.pid])
    begin = time.monotonic()
    timer.start()
    for line in process.stderr:
        lines.append(line[:400])
    status = process.wait()
    timer.cancel()
    took = time.monotonic() - begin
    return (None if took >= limit else status), took, list(lines)


def explain():
    """Repeats each stopped call up to the end of type checking, of the SIL optimizer and of LLVM, until one hangs."""
    for path in sorted(HANG.glob("*.json"))[:3]:
        args = plain(json.loads(path.read_text()))
        phases = [("type checking", ["-typecheck", "-debug-time-function-bodies", "-debug-time-expression-type-checking"], 200000),
                  ("SIL generation", ["-emit-silgen", "-o", "/dev/null"], 200),
                  ("SIL optimizer", ["-emit-sil", "-o", "/dev/null", "-Xllvm", "-sil-print-pass-name"], 400),
                  ("LLVM", ["-emit-object", "-o", "/dev/null"], 200)]
        for name, extra, keep in phases:
            status, took, lines = phase(args + extra, PHASE_LIMIT, keep)
            if name == "type checking":
                timed = [l for l in lines if re.match(r"\d+(\.\d+)?ms", l)]
                rest = [l for l in lines if not re.match(r"\d+(\.\d+)?ms", l)]
                lines = sorted(set(timed), key=lambda l: -float(l.split("ms")[0]))[:60] + rest[-60:]
            report = HANG / f"{path.stem}-{name.replace(' ', '-')}.txt"
            report.write_text("".join(lines))
            state = "HANGS" if status is None else f"status {status}"
            note(f"PHASE {path.stem}: {name} {state} after {took:.0f} s")
            print(WATCH.read_text().splitlines()[-1], flush=True)
            if status != 0:
                print("".join(lines[:15] if name == "type checking" else lines[-15:]), flush=True)
                break


def main():
    mode, rest = sys.argv[1], sys.argv[2:]
    if mode == "start":
        start(rest[0], rest[1:])
    elif mode == "watch":
        watch(rest[0], rest[1:])
    elif mode == "wait":
        fresh = not RESULT.exists()         # after the end the logs are already uploaded
        wait(float(rest[0]))
        if fresh and "GITHUB_OUTPUT" in os.environ:
            with open(os.environ["GITHUB_OUTPUT"], "a") as f:
                f.write("news=yes\n")
    elif mode == "result":
        sys.exit(result(float(rest[0])))
    elif mode == "explain":
        explain()


main()
