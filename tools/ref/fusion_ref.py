"""Reference implementation of the shared math contract (docs/SPEC.md, chapter 6).

Angles in degrees, time in seconds. Mirrors ios/Packages/MosKit/Sources/MosFusion.
"""
from __future__ import annotations

import math

import numpy as np

G = 9.81
EPS = 1e-9


def clamp(x, lo=0.0, hi=1.0):
    return min(max(x, lo), hi)


# ------------------------------------------------------------ 6.1 attitude
def quat_to_matrix(q):
    w, x, y, z = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])


def roll_pitch(R_WB):
    roll = math.degrees(math.atan2(R_WB[2, 1], R_WB[2, 2]))
    pitch = math.degrees(-math.asin(clamp(R_WB[2, 0], -1, 1)))
    return roll, pitch


def linear_acceleration(a_B, R_WB):
    return np.asarray(a_B) - R_WB.T @ np.array([0, 0, G])


# --------------------------------------------------------- 6.2 calibration
def long_axis(gyro, z):
    """Main rotation axis of the rates perpendicular to z. Returns (axis, eigenvalue ratio)."""
    g = np.asarray(gyro)
    z = np.asarray(z) / np.linalg.norm(z)
    p = g - np.outer(g @ z, z)
    w, v = np.linalg.eigh(p.T @ p)
    return v[:, 2], w[2] / max(w[1], EPS)


def choose_sign(roll_candidate, right_turn_rate):
    """+1 if leaning right goes together with turning right, else -1."""
    r, y = np.asarray(roll_candidate), np.asarray(right_turn_rate)
    return 1.0 if float(np.sum((r - r.mean()) * (y - y.mean()))) >= 0 else -1.0


def mount_matrix(x, z):
    z = np.asarray(z) / np.linalg.norm(z)
    x = np.asarray(x) - np.dot(x, z) * z
    x = x / np.linalg.norm(x)
    return np.array([x, np.cross(z, x), z])


# -------------------------------------------------------- 6.3 segmentation
def segment_turns(t, phi, hyst=5.0, tmin=0.6, tmax=6.0):
    """List of (start, end, sign). Boundaries are interpolated zero crossings."""
    out, sign, start, zero = [], 0, None, None

    def close(end):
        if sign and tmin <= end - start <= tmax:
            out.append((start, end, sign))

    for i in range(len(t)):
        if i and ((phi[i - 1] <= 0 < phi[i]) or (phi[i - 1] >= 0 > phi[i])):
            a, b = abs(phi[i - 1]), abs(phi[i])
            zero = t[i - 1] + (t[i] - t[i - 1]) * a / (a + b)
        s = 1 if phi[i] > hyst else -1 if phi[i] < -hyst else 0
        if s and s != sign:
            boundary = t[i] if zero is None else zero
            close(boundary)
            sign, start = s, boundary
    if sign:
        close(t[-1])
    return out


# ------------------------------------------------------------- 6.4 metrics
def cross_slope(alpha_deg, psi_deg):
    return math.degrees(math.atan(math.tan(math.radians(alpha_deg)) * math.sin(math.radians(psi_deg))))


def turn_metrics(t, phi_l, phi_r, span, yaw_l=None, yaw_r=None, beta=0.0):
    start, end, sign = span
    T = end - start
    t, phi_l, phi_r = map(np.asarray, (t, phi_l, phi_r))
    yaw_l = np.zeros_like(phi_l) if yaw_l is None else np.asarray(yaw_l)
    yaw_r = np.zeros_like(phi_r) if yaw_r is None else np.asarray(yaw_r)
    m = (t >= start) & (t <= end)
    ts = t[m]
    ea_l, ea_r = np.abs(phi_l[m] - beta), np.abs(phi_r[m] - beta)
    out, inn = (ea_l, ea_r) if sign > 0 else (ea_r, ea_l)  # right turn: left ski is outside
    max_out = float(out.max())
    t80 = float(ts[np.argmax(out >= 0.8 * max_out)] - start)
    mid = (ts >= start + 0.1 * T) & (ts <= start + 0.9 * T)
    mean = (phi_l + phi_r) / 2
    yl, yr = yaw_l[m], yaw_r[m]
    p_yaw = 100 * clamp(1 - np.abs(yl - yr).sum() / ((np.abs(yl) + np.abs(yr)).sum() / 2 + EPS))
    p_roll = 100 * clamp(1 - np.abs(phi_l[m] - phi_r[m]).mean() / max(np.abs(mean[m]).max(), 15))
    rate = np.abs(np.gradient(mean, t))
    win = (t >= start - 0.3) & (t <= start + 0.3)
    return {
        "duration": T,
        "max_ea": max_out,
        "t80": t80,
        "early_edging": 100 * clamp(1 - (t80 / T - 0.15) / 0.5),
        "edge_similarity": 100 * clamp(1 - np.abs(ea_l - ea_r)[mid].mean() / max(max_out, EPS)),
        "parallelism": 0.6 * p_yaw + 0.4 * p_roll,
        "roll_rate": float(rate[win].max()),
        "a_frame": bool(((out - inn) > 8).mean() >= 0.4 and max_out > 15),
    }


def g_force(a):
    return float(np.linalg.norm(a) / G)


def jump_height(t_air):
    return G * t_air ** 2 / 8


def find_jumps(t, g_l, g_r, gmax=0.3, tmin=0.15, land_g=2.0, land_within=0.3):
    jumps, start, pending = [], None, None
    for ti, a, b in zip(t, g_l, g_r):
        if a < gmax and b < gmax:
            start = ti if start is None else start
            continue
        if start is not None:
            if ti - start > tmin:
                pending = (ti, ti - start)
            start = None
        if pending:
            if ti - pending[0] > land_within:
                pending = None
            elif max(a, b) > land_g:
                jumps.append(pending[1])
                pending = None
    return jumps


# --------------------------------------------------------------- 6.5 index
WEIGHTS = {"EA": 0.15, "EE": 0.12, "ES": 0.10, "PAR": 0.18, "BAL": 0.20, "DYN": 0.15, "RHY": 0.10}


def msi_from_score(s):
    return int(math.floor(160 * (s / 100) ** 0.92 + 0.5))


def subscores(ea, ee, es, par, backseat_share, f_fm, g_peak, cv):
    return {
        "EA": 100 * clamp((ea - 15) / 45), "EE": ee, "ES": es, "PAR": par,
        "BAL": 100 * clamp(1 - backseat_share / 0.5) * (0.5 + 0.5 * f_fm),
        "DYN": 100 * clamp((g_peak - 1.0) / 1.2), "RHY": 100 * clamp(1 - cv / 0.5),
    }


def weighted_score(sub, rough_terrain=False):
    used = {k: w for k, w in WEIGHTS.items() if not (rough_terrain and k in ("EA", "EE"))}
    return sum(w * sub[k] for k, w in used.items()) / sum(used.values())


# ------------------------------------------------------ 6.6 lift automaton
class LiftDetector:
    """1 Hz state machine: PAUSE, RUN, LIFT."""

    def __init__(self):
        self.state, self.rate, self.alt = "PAUSE", None, None
        self.climb = self.near = self.stop = 0.0
        self.since = 1e9

    def step(self, alt, speed=0.0, roll_var=0.0, edge_changes=0, on_lift_line=False, dt=1.0):
        if self.alt is not None:
            r = (alt - self.alt) / dt
            self.rate = r if self.rate is None else self.rate + (r - self.rate) * dt / (10 + dt)
        self.alt = alt
        rate = self.rate or 0.0
        calm = roll_var < 4 and edge_changes == 0
        self.climb = self.climb + dt if rate > 0.5 and calm else 0
        self.near = self.near + dt if on_lift_line and calm and speed > 1 else 0
        self.stop = self.stop + dt if speed < 1 else 0
        self.since += dt
        want = self.state
        if self.climb >= 30 or self.near >= 10:
            want = "LIFT"
        elif rate < -0.3 and speed > 2.5 and edge_changes >= 2:
            want = "RUN"
        elif self.stop > 20 and rate <= 0.5:
            want = "PAUSE"
        if want != self.state and self.since >= 10:
            self.state, self.since = want, 0
        return self.state
