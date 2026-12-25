// What firmware 2.3 adds, without hardware. g++ -std=c++17 -O2 -Wall -Wextra -I../mos_fw test_v23.cpp -o test_v23
#undef NDEBUG
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <limits>
#include "stream.h"
#include "health.h"
#include "power.h"
#include "gatt.h"
using namespace mos;

static Reading at(float x) { Reading r; r.a = {x, 0, kG}; r.w = {0, 0, x}; return r; }

int main() {
  // Missing readings: the turn stays complete. 90 deg/s for one second, acceleration says nothing about it.
  for (int missing : {0, 1, 4, 8, 20, 39}) {
    Attitude f;
    int64_t t = 1000000;
    for (int i = 0; i < 400; i++, t += kTickUs) f.add(t, {}, {0, 0, kG});
    for (int i = 0; i < 400; i++, t += kTickUs)
      if (i < 200 || i >= 200 + missing) f.add(t, {0, 0, 90 * kDeg}, {0, 0, kG});
    const float yaw = 2 * atan2f(f.filter.q3, f.filter.q0) / kDeg;
    printf("%2d missing: %.3f deg\n", missing, yaw);
    assert(fabsf(yaw - 90) < .1f);
  }
  {  // Longer than 100 ms: nothing is made up, the tilt is found again.
    Attitude f;
    int64_t t = 1000000;
    for (int i = 0; i < 800; i++, t += kTickUs) f.add(t, {}, {0, 0, kG});
    t += 500000;
    for (int i = 0; i < 800; i++, t += kTickUs) f.add(t, {}, {0, kG * sinf(.5f), kG * cosf(.5f)});
    assert(fabsf(f.filter.roll() - .5f) < .02f && fabsf(f.filter.norm() - 1) < 1e-4f);
  }
  {  // The samples lie on the grid of the protocol, also for days and with readings left out.
    for (int64_t t0 : {int64_t(0), int64_t(4294967296LL * 1000)}) {
      SampleGrid s;
      Reading out;
      int64_t stamp, first = -1;
      int n = 0;
      double worst = 0;
      for (int i = 0; i < 400 * 600; i++) {
        const int64_t t = t0 + int64_t(i) * kTickUs;
        if (i % 97 == 50) continue;                          // a single missing one
        if (!s.add(t, at(float(i % 4000)), false, out, stamp)) continue;
        if (first < 0) first = stamp;
        worst = fmax(worst, fabs(double(stamp - first) - n * 1e6 / 104));
        if (i % 4000 > 20) assert(fabs(out.a.x - double(stamp - t0) / kTickUs + (i / 4000) * 4000) < 1.6);
        ++n;
      }
      assert(worst < 1.01 && abs(n - 104 * 600) <= 1);
    }
  }
  {  // Slow rate, a new start at a change of the rate, and a reading at the end of the range is not averaged away.
    SampleGrid s;
    Reading out, r = at(1);
    int64_t stamp, last = 0;
    int n = 0;
    for (int i = 0; i < 4000; i++) if (s.add(i * kTickUs, r, true, out, stamp)) { if (n++) assert(stamp - last == 100000); last = stamp; }
    assert(n == 100);
    int railed = 0;
    for (int i = 4000; i < 8000; i++) {
      Reading x = r;
      if (i == 6000) { x.railed = true; x.a.x = 16 * kG; }
      if (s.add(i * kTickUs, x, false, out, stamp) && out.railed) { ++railed; assert(out.a.x == 16 * kG); }
    }
    assert(railed == 1);
  }
  // A hole at every place of the grid: nothing measured gets lost before it, the grid goes on behind it, and never backwards.
  for (int start = 400; start < 440; start++) for (int hole : {9, 12, 20, 24, 28, 40}) {
    SampleGrid s;
    Reading out;
    int64_t stamp, first = -1, before = 0;
    int n = 0;
    for (int i = 0; i < start; i++) if (s.add(i * kTickUs, at(float(i)), false, out, stamp)) { if (!n++) first = stamp; n %= 4; if (n == 1) first = stamp; before = stamp; }
    const int64_t last = int64_t(start - 1) * kTickUs, back = last + int64_t(hole) * kTickUs;
    if (s.pending(out, stamp)) { assert(fabs(out.a.x * kTickUs - double(stamp)) <= kTickUs / 2 + 1); if (!n) first = stamp; n = n % 4 + 1; before = stamp; }
    assert(last - before < 9616 - kTickUs / 2 + 1);
    while (n % 4) { s.skip(); ++n; }
    s.resume(back);
    int64_t next = -1;
    for (int i = 0; i < 40 && next < 0; i++) if (s.add(back + i * kTickUs, at(float(start - 1 + hole + i)), false, out, stamp)) { next = stamp; assert(fabs(out.a.x * kTickUs - double(stamp)) < 1300); }
    assert(next >= back && next - first >= 38460 && next - before <= std::max<int64_t>(back - before, 38463 + kTickUs));
  }
  {  // Offsets from the flash memory.
    BiasModel good;
    assert(good.valid());
    for (int i = 0; i < 20; i++) { good.add(float(i), {.01f * kDeg * i, 0, 0}); assert(good.valid()); }
    const float inf = std::numeric_limits<float>::infinity();
    for (float bad : {NAN, inf, -inf, 1000 * kDeg}) {
      BiasModel b = good; b.b0.x = bad; assert(!b.valid());
      b = good; b.b[3].y = bad; assert(!b.valid());
      b = good; b.k.z = bad; assert(!b.valid());
      b = good; b.T[2] = bad == 1000 * kDeg ? 500 : bad; assert(!b.valid());
    }
    BiasModel b; b.add(20, {}); b.next = 5; assert(!b.valid());
    assert(sizeof(BiasModel) == 296);                        // 2.2 can still read it
  }
  {  // Two halves of a still window do not make a whole one.
    StillDetector d;
    BiasModel b;
    int n = 0;
    for (int part = 0; part < 6; part++) {
      for (int i = 0; i < 300; i++) n += d.update({5 * kDeg, 0, 0}, {0, 0, kG}, 20, .0025f, b);
      d.reset();
    }
    assert(!n && !b.count);
    d.relaxed = true;                                        // the app sends this while the rider stands or sits
    for (int i = 0; i < 1300; i++) n += d.update({8 * kDeg, 0, 0}, {0, 0, kG}, 20, .0025f, b);
    assert(n == 1 && b.count == 1 && fabsf(b.at(20).x / kDeg - 8) < .01f);
    d.reset(); d.force = true;                               // the rider asked for it
    for (int i = 0; i < 700; i++) n += d.update({5 * kDeg, 0, 0}, {0, 0, kG}, 20, .0025f, b);
    assert(n == 2 && fabsf(b.at(20).x / kDeg - 5) < .01f && !d.force);
  }
  {  // Failed measurements of the battery.
    BatteryFilter f;
    assert(f.value() == 0);
    for (int i = 0; i < 8; i++) f.add(i == 3 ? 0 : 3900 + i);
    assert(f.value() >= 3900 && f.value() <= 3907);
    f.add(3300);                                             // one sag under load
    assert(f.value() >= 3900);
    for (int i = 0; i < 8; i++) f.add(0);
    assert(f.value() == 0);
  }
  {  // A motion sensor that is frozen or deaf, and when it counts as good again.
    ImuWatch w;
    uint8_t b[14] = {1};
    for (int i = 0; i < 30; i++) { b[1] = uint8_t(i); w.got(b); }
    assert(w.fine());
    for (int i = 0; i < 39; i++) w.got(b);
    assert(!w.frozen());
    w.got(b);
    assert(w.broken());
    w.restart();
    for (int i = 0; i < 39; i++) { w.got(b); assert(!w.fine()); }
    for (int i = 0; i < 25; i++) { b[2]++; w.got(b); }
    assert(w.fine());
    for (int i = 0; i < 19; i++) w.miss();
    assert(!w.broken());
    w.miss();
    assert(w.broken());
  }
  {  // Load: single pauses are no reason to run faster, repeated ones are, once.
    LoadWatch l;
    int up = 0;
    for (uint32_t t = 0; t < 60000; t += 2) up += l.add(t, t % 4000 == 0);
    assert(!up);
    for (uint32_t t = 60000; t < 69000; t += 2) up += l.add(t, t % 1000 == 0);
    assert(up == 1);
  }
  {  // Display: asleep after 30 s in the dark, never two commands within 120 ms.
    PanelRest p;
    assert(p.update(29999, false) == PanelRest::stay && p.update(30000, false) == PanelRest::sleep);
    assert(p.update(30050, true) == PanelRest::stay && p.update(30130, true) == PanelRest::wake);
    assert(!p.ready(30200) && p.ready(30250));
  }
  {  // A gentle long turn keeps the fast rate, rest still ends it.
    Power p{};
    assert(p.update(20000, .05f, 25) == 0 && p.update(33000, .05f, 5) == 1);
  }
  assert(MOS_FW_MAJOR == 2 && sizeof(ImuPacket) == 88 && sizeof(StatusPacket) == 9 && sizeof(CalibPacket) == 40);
  puts("ALL OK");
}
