import math
import sys
from pathlib import Path

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).parent))
import fusion_ref as f

t = np.arange(0, 10 + 1e-9, 1 / 104)


def wave(amp):
    return amp * np.sin(2 * math.pi * t / 2.0)


def metrics(left, right):
    spans = f.segment_turns(t, (left + right) / 2)
    return spans, [f.turn_metrics(t, left, right, s) for s in spans]


def med(ms, k):
    return float(np.median([m[k] for m in ms]))


def test_ideal_turns():
    spans, ms = metrics(wave(40), wave(40))
    assert len(spans) == 10
    assert med(ms, "max_ea") == pytest.approx(40, abs=1)
    assert med(ms, "t80") == pytest.approx(0.295, abs=0.011)
    assert med(ms, "early_edging") == pytest.approx(71, abs=1)
    assert med(ms, "edge_similarity") == pytest.approx(100)
    assert med(ms, "parallelism") == pytest.approx(100)
    assert med(ms, "roll_rate") == pytest.approx(125.7, abs=2)
    assert not any(m["a_frame"] for m in ms)


def test_a_frame():
    s = np.sign(wave(1))
    left = np.where(s > 0, wave(40), wave(25))  # left ski is outside in right turns
    right = np.where(s > 0, wave(25), wave(40))
    _, ms = metrics(left, right)
    assert all(m["a_frame"] for m in ms)


def test_static_and_jump():
    assert f.g_force([0, 0, 9.81]) == pytest.approx(1.0)
    assert f.jump_height(0.4) == pytest.approx(0.196, abs=0.005)
    tt = np.arange(0, 2, 1 / 104)
    g = np.where((tt >= 1) & (tt < 1.4), 0.05, np.where((tt >= 1.4) & (tt < 1.5), 3.0, 1.0))
    j = f.find_jumps(tt, g, g)
    assert len(j) == 1 and j[0] == pytest.approx(0.4, abs=0.02)
    assert f.find_jumps(tt, g, np.ones_like(g)) == []


@pytest.mark.parametrize("s,msi", [(60, 100), (80, 130), (95, 153), (100, 160), (0, 0)])
def test_msi(s, msi):
    assert f.msi_from_score(s) == msi


def test_weights_and_balance():
    assert sum(f.WEIGHTS.values()) == pytest.approx(1)
    sub = f.subscores(60, 100, 100, 100, 0, 1, 2.2, 0)
    assert f.weighted_score(sub) == pytest.approx(100)
    assert f.subscores(60, 100, 100, 100, 0, 0, 2.2, 0)["BAL"] == pytest.approx(50)


def test_lift():
    d = f.LiftDetector()
    states = [d.step(1000 + i) for i in range(41)]
    assert states[-1] == "LIFT" and states[20] != "LIFT"
    for i in range(30):
        s = d.step(1040 - 3 * i, speed=10, roll_var=400, edge_changes=5)
    assert s == "RUN"


def test_mounting_is_recovered():
    rng = np.random.default_rng(1)
    z = np.array([0.2, -0.3, 0.9])
    z /= np.linalg.norm(z)
    R = f.mount_matrix([1, 0.4, 0], z)
    roll_rate = np.cos(2 * math.pi * t / 2) * 125
    yaw = -40 * np.sin(2 * math.pi * t / 2)  # leaning right, turning right
    body = np.column_stack([roll_rate, rng.normal(0, 8, t.size), yaw])
    x, ratio = f.long_axis(body @ R, z)
    assert ratio > 4
    cand = np.sign(x @ R[0]) * wave(40)
    x *= f.choose_sign(cand, -yaw)
    assert math.degrees(math.acos(min(1, x @ R[0]))) < 2


def test_attitude_signs():
    a = math.radians(30) / 2
    roll, pitch = f.roll_pitch(f.quat_to_matrix([math.cos(a), math.sin(a), 0, 0]))
    assert roll == pytest.approx(30) and pitch == pytest.approx(0)
    roll, pitch = f.roll_pitch(f.quat_to_matrix([math.cos(a), 0, math.sin(a), 0]))
    assert pitch == pytest.approx(30)  # nose down = forward lean
    assert f.cross_slope(20, 90) == pytest.approx(20)
