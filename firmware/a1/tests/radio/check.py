#!/usr/bin/env python3
"""usage: check.py <out folder>: what the simulated phone received, against what it had to receive. Ends with 1 if something is wrong."""
import math, re, struct, sys

bad = 0


def check(ok, what):
    global bad
    print("ok   " if ok else "WRONG", what)
    bad += not ok


class Ride:
    def __init__(self, folder, name):
        self.packets, self.states, self.events, self.diagnosis = ([], []), ([], []), ([], []), ([], [])
        for line in open(f"{folder}/{name}.phone.txt"):
            m = re.search(r"  ([PSDE]) (\d) (\d+)? ?(.*)$", line)
            if not m: continue
            side, t = int(m[2]), int(m[3] or 0) / 1e6
            if m[1] == "E":
                text, value = m[4].rsplit(" ", 1)
                self.events[side].append((t, text, int(value)))
                continue
            b = bytes.fromhex(m[4])
            if m[1] == "S": self.states[side].append((t, b))
            elif m[1] == "D": self.diagnosis[side].append((t, struct.unpack("<BBBBHHHHHHHHHHI", b)))
            else:
                seq, ms, flags, n = struct.unpack_from("<HIBB", b)
                q = [struct.unpack_from("<4h", b, 8 + 20 * i) for i in range(n)]
                self.packets[side].append((t, seq, ms / 1000, flags, [2 * math.atan2(x[1], x[0]) for x in q]))

    def when(self, side, text): return [t for t, what, _ in self.events[side] if what == text]
    def values(self, side, text): return [v for _, what, v in self.events[side] if what == text]
    def between(self, side, a, b): return [p for p in self.packets[side] if a <= p[0] < b]


def late(packets):
    """Newest reading of each packet: seconds between its time and its arrival."""
    return [p[0] - p[2] - 3 / 104 for p in packets]


def turned(packets):
    """Seconds by which the sensor's time is late, seen from the turning: 45 degrees at 0.4 Hz from second 5 on. `t` is the phone's."""
    s = c = 0.0
    for _, _, t, _, angles in packets:
        for i, a in enumerate(angles):
            f = 2 * math.pi * .4 * (t + i / 104 - 5)
            s += a * math.sin(f); c += a * math.cos(f)
    return math.atan2(c, s) / (2 * math.pi * .4)


def steady(r, side, a, b, name):
    p = r.between(side, a, b)
    steps = [(y[1] - x[1]) & 0xFFFF for x, y in zip(p, p[1:])]
    check(steps and set(steps) == {1}, f"{name}: no packet missing or twice ({len(p)})")
    # The sensor counts in whole milliseconds. Every 30 s the phone sends its time, late by another radio delay each time: this step is
    # in firmware 2.2 as well and taken out by the app (PacketClock).
    jumps = [(y[0], abs(y[2] - x[2] - 4 / 104)) for x, y in zip(p, p[1:])]
    calm = max(j for t, j in jumps if t % 30 > 1)
    check(calm < .005 and max(j for _, j in jumps) < .06,
          f"{name}: largest step in the times {1000 * calm:.1f} ms, {1000 * max(j for _, j in jumps):.1f} ms after a new time from the phone")
    d = late(p)
    check(max(d) < .15, f"{name}: newest value {1000 * min(d):.0f} to {1000 * max(d):.0f} ms old on arrival")
    rate = 4 * (len(p) - 1) / (p[-1][0] - p[0][0])
    check(abs(rate - 104) < .5, f"{name}: {rate:.2f} values/s")
    return p


def main(folder):
    side_names = ("left", "right")
    r = Ride(folder, "normal")
    for s, n in enumerate(side_names):
        check(r.values(s, "MTU") == [247] and r.values(s, "mounting read back, same") == [1], f"normal {n}: connected, mounting kept")
        check(r.values(s, "timeout") == [200] and r.values(s, "interval") == [36], f"normal {n}: 45 ms, 2 s until lost")
        check(all(b[:3] == bytes([s, 2, 10]) and b[7] == 0 and struct.unpack_from("<H", b, 4)[0] == 3900 for _, b in r.states[s]) and len(r.states[s]) > 6,
              f"normal {n}: state every 5 s, side, firmware 2.10, no error")
        steady(r, s, 5, 44, f"normal {n}")
        check(not any(r.diagnosis[s][-1][1][4:12]), f"normal {n}: no trouble counted, longest pause {r.diagnosis[s][-1][1][13]} ms")
    phase = [turned(r.between(s, 10, 44)) for s in (0, 1)]
    check(0 < min(phase) and max(phase) < .06, "normal: time of the sensors late by %.1f and %.1f ms" % tuple(1000 * x for x in phase))

    r = Ride(folder, "crystals")
    for s, n in enumerate(side_names): steady(r, s, 5, 99, f"motion sensor -7/+7 %, crystals +90/-90 ppm {n}")
    for a in (10, 40, 70):
        phase = [turned(r.between(s, a, a + 25)) for s in (0, 1)]
        check(0 < min(phase) and max(phase) < .06, f"  from second {a}: time late by %.1f and %.1f ms" % tuple(1000 * x for x in phase))

    r = Ride(folder, "second")
    for s, n in enumerate(side_names):
        p = r.packets[s]
        check(not r.when(s, "disconnected, reason") and not r.between(s, 15.06, 16), f"1 s of silence {n}: nothing arrives, the connection stays")
        # What the radio already has cannot be taken back: 3 packets and one just handed on, the app knows them as late by their time. Everything that waited longer than 200 ms in front of it is dropped.
        after = r.between(s, 16, 25)
        old = [x for x in late(after) if x > .3]
        check(len(old) <= 4 and max(late(after)[len(old):]) < .3, f"1 s of silence {n}: {len(old)} packets from before, at most {1000 * max(old):.0f} ms old, then only new ones")
        i = p.index(after[len(old)])
        gap = (p[i][1] - p[i - 1][1]) & 0xFFFF
        check(abs(p[i][2] - p[i - 1][2] - gap * 4 / 104) < .01 and gap > 10, f"1 s of silence {n}: {gap - 1} packets given up, numbers and times still fit")
        check(after[-1][0] > 24.9 and max(late(r.between(s, 16.5, 25))) < .15, f"1 s of silence {n}: as before half a second later")

    for name in ("second", "app"):
        r = Ride(folder, name)
        for s, n in enumerate(side_names):
            d = r.diagnosis[s][-1][1]
            check(d[13] < 50 and not any(d[4:11]), f"silence, ride {name} {n}: the motion sensor is read all the time, longest pause {d[13]} ms, nothing lost in it")

    r = Ride(folder, "away")
    for s, n in enumerate(side_names):
        back = [t for t in r.when(s, "connected") if t > 14]
        check(len(back) == 1 and back[0] < 24, f"5 s of silence {n}: connected again after {back[0] - 19:.1f} s")
        after = r.between(s, back[0], 30)
        check(after and max(late(after)) < .15 and after[-1][0] > 29.9, f"5 s of silence {n}: again values {after[0][0] - 19:.1f} s after the silence, none from before, oldest {1000 * max(late(after)):.0f} ms")

    r = Ride(folder, "stuck")
    after = [b[7] & 1 for t, b in r.states[0] if t > 12.5]
    check(len(after) >= 3 and all(after) and len(r.states[0]) < 12, f"stuck motion sensor from second 10: error in all {len(after)} states behind it, {len(r.states[0])} states in all")
    check(not any(b[7] for _, b in r.states[1]) and r.packets[0][-1][0] < 10.5 and r.packets[1][-1][0] > 29.9, "stuck: no values from it, the other side goes on")

    r = Ride(folder, "still")
    for s, n in enumerate(side_names):
        gone, back = r.when(s, "disconnected, reason"), r.when(s, "connected")
        check(len(gone) == 1 and 194 < gone[0] < 199, f"lying still {n}: sleeps at second {gone[0]:.0f}")
        check(len(back) == 2 and 215 < back[1] < 217, f"moved at second 215 {n}: connected {back[1] - 215:.1f} s later")
    r = Ride(folder, "asleep")
    for s, n in enumerate(side_names):
        gone, back = r.when(s, "disconnected, reason"), r.when(s, "connected")
        check(len(gone) == 1 and gone[0] < 10.5 and len(back) == 2 and 20 < back[1] < 22, f"sent to sleep {n}: off at once, back {back[1] - 20:.1f} s after a movement")
    r = Ride(folder, "empty")
    gone, back = r.when(0, "disconnected, reason"), r.when(0, "connected")
    check(len(gone) == 1 and 12 < gone[0] < 22, f"battery 3.38 V from second 12: off at second {gone[0]:.0f}, also while recording")
    check(len(back) == 2 and 35 < back[1] < 85, f"battery 4.05 V from second 35: back at second {back[-1]:.0f}")
    check(len(r.when(1, "connected")) == 1 and r.packets[1][-1][0] > 94.9, "the other side goes on")
    print("radio ok" if not bad else f"{bad} WRONG")
    return bad > 0


sys.exit(main(sys.argv[1]))
