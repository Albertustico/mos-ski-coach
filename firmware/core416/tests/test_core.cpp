// Host tests of the core. Everything here is a model on a computer, no sensor was involved.
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>
#include "chip.h"
#include "../from_2.3/power.h"
using namespace mos416;

static int bad = 0;
#define CHECK(x, ...) do { if (!(x)) { bad++; printf("FAILED line %d: %s   ", __LINE__, #x); printf(__VA_ARGS__); puts(""); } } while (0)

static int16_t q(double v) { return int16_t(lround(fmax(-32768, fmin(32767, v)))); }
// deg/s about x, g
static Raw raw(double wx, double ax, double ay, double az) { return {{q(wx / .07), 0, 0}, {q(ax / .000488), q(ay / .000488), q(az / .000488)}}; }

struct Got { int64_t at; ImuPacket p; };
struct Rig {
  Chip chip;
  Core core;
  Fifo<Chip> fifo{chip};
  std::vector<Got> got;
  std::mt19937 rnd{7};
  int64_t blockedUntil = 0;
  int lateUs = 300;                                       // until the processor gets to it
  void until(double s) {
    const int64_t end = int64_t(s * 1e6);
    int64_t poll = chip.t + 50000;
    while (chip.t < end) {
      chip.run(chip.t + 50);
      if (chip.t < blockedUntil || (!chip.watermark() && chip.t < poll)) continue;
      chip.run(chip.t + rnd() % (lateUs + 1));
      fifo.service(core, [&](const ImuPacket& p) { got.push_back({chip.t, p}); });
      poll = chip.t + 50000;
    }
  }
  void start() { start(uint32_t(chip.t / 1000)); }         // the phone counts from the same moment
  void start(uint32_t phone) {
    uint8_t s[5] = {3, uint8_t(phone), uint8_t(phone >> 8), uint8_t(phone >> 16), uint8_t(phone >> 24)};
    core.command(s, 5, uint32_t(chip.t / 1000));
    uint8_t go = 1;
    core.command(&go, 1, 0);
  }
};
static double rollOf(const ImuSample& s) {
  const double a = s.q[0], b = s.q[1], c = s.q[2], d = s.q[3];
  return atan2(2 * (a * b + c * d), a * a - b * b - c * c + d * d) / kDeg;
}
static double sine(double t) { return 45 * sin(2 * M_PI * .4 * t); }
static Raw rolling(double t) {
  const double x = t < 3 ? 0 : sine(t - 3), w = t < 3 ? 0 : 45 * 2 * M_PI * .4 * cos(2 * M_PI * .4 * (t - 3));
  return raw(w, 0, sin(x * M_PI / 180), cos(x * M_PI / 180));
}

int main() {
  // Any oscillator within 7 %: 104 values per second of the crystal, times right, angle right
  for (double off : {-.07, -.03, -.01, 0., .002, .03, .07}) {
    Rig r; r.chip.odr = 416 * (1 + off); r.chip.world = rolling;
    r.until(1); r.start(); r.until(61);
    const double span = (r.got.back().p.t_ms - r.got.front().p.t_ms) / 1000., rate = (r.got.size() - 1) * 4 / span;
    double worst = 0, time = 0;
    for (size_t i = 0; i < r.got.size(); i++) {
      const auto& p = r.got[i].p;
      if (i) CHECK(uint16_t(p.seq - r.got[i - 1].p.seq) == 1, "seq");
      if (i) time = fmax(time, fabs(p.t_ms - r.got[i - 1].p.t_ms - 4000 / 104.));
      for (int j = 0; j < 4; j++) {
        const double t = p.t_ms / 1000. + j / 104.;
        if (t > 5) worst = fmax(worst, fabs(rollOf(p.s[j]) - sine(t - 3)));
      }
    }
    printf("oscillator %+5.1f %%: %.3f values/s, period %.2f us, largest angle error %.2f deg, packet distance off by up to %.2f ms\n", off * 100, rate, r.fifo.clock.period(), worst, time);
    CHECK(fabs(rate - 104) < .02, "%f", rate);
    CHECK(fabs(r.fifo.clock.period() / (1e6 / r.chip.odr) - 1) < 3e-4, "period");
    CHECK(worst < 1, "%f deg", worst);
    CHECK(time < 1.01, "%f ms", time);
    CHECK(r.fifo.trouble.overruns + r.fifo.trouble.uncounted + r.fifo.trouble.stalls == 0, "trouble");
  }

  // The oscillator drifts while the sensor cools down, the processor is often late
  {
    Rig r; r.lateUs = 4000; r.chip.world = rolling; r.until(1); r.start();
    double worst = 0; size_t k = 0;
    for (int s = 2; s < 200; s++) { r.chip.odr = 416 * (1 + .02 * s / 200); r.until(s); }
    for (; k < r.got.size(); k++) {
      const double t = r.got[k].p.t_ms / 1000.;
      if (t > 5) worst = fmax(worst, fabs(rollOf(r.got[k].p.s[0]) - sine(t - 3)));
    }
    printf("drift 2 %% in 200 s, processor up to 4 ms late: largest angle error %.2f deg\n", worst);
    CHECK(worst < 1.2, "%f", worst);
  }

  // 30 min with another oscillator in every boot: the clocks of the two stay together
  {
    double at[2];
    for (int k = 0; k < 2; k++) {
      Rig r; r.chip.odr = k ? 429 : 405;
      r.chip.world = [](double t) { return raw(0, 0, 0, t > 1800 ? 3 : 1); };
      r.until(1); r.start(); r.until(1801);
      at[k] = 0;
      for (auto& g : r.got) for (int j = 0; j < 4; j++) if (!at[k] && g.p.s[j].a[2] > 4000) at[k] = g.p.t_ms + j * (g.p.flags & FL_LIFT ? 100. : 1000 / 104.);
      CHECK(r.got.back().p.flags & FL_LIFT || at[k], "rest");
    }
    printf("the same shock after 30 min: %.1f and %.1f ms\n", at[0], at[1]);
    CHECK(at[0] && fabs(at[0] - at[1]) < 101, "one place of the 10 Hz grid");
  }
  // the same without rest: shock seen at 104 Hz
  {
    double at[2];
    for (int k = 0; k < 2; k++) {
      Rig r; r.chip.odr = k ? 429 : 405;
      r.chip.world = [](double t) { Raw v = rolling(t); if (t > 600) v.a[2] = 8000; return v; };
      r.until(1); r.start(); r.until(601);
      at[k] = 0;
      for (auto& g : r.got) for (int j = 0; j < 4; j++) if (!at[k] && g.p.s[j].a[2] == 8000) at[k] = g.p.t_ms + j * 1000 / 104.;
    }
    printf("the same shock after 10 min in motion: %.1f and %.1f ms\n", at[0], at[1]);
    CHECK(fabs(at[0] - 600000) < 12 && fabs(at[1] - 600000) < 12, "%f %f", at[0], at[1]);
  }

  // Processor busy: 0.3 s are still in the FIFO, 1.2 s are not. Nothing is mixed up, the hole is visible in the time.
  {
    Rig r; r.chip.world = rolling; r.until(1); r.start(); r.until(20);
    r.blockedUntil = 20300000; r.until(25);
    CHECK(r.fifo.trouble.overruns == 0, "0.3 s fit");
    for (size_t i = 1; i < r.got.size(); i++) CHECK(fabs(r.got[i].p.t_ms - r.got[i - 1].p.t_ms - 38.46) < 1.1, "no hole after 0.3 s");
    r.blockedUntil = 26200000; r.until(40);
    CHECK(r.fifo.trouble.overruns == 1, "%u", r.fifo.trouble.overruns);
    int holes = 0; double hole = 0, worst = 0;
    for (size_t i = 1; i < r.got.size(); i++) {
      const double d = r.got[i].p.t_ms - double(r.got[i - 1].p.t_ms);
      if (d > 45) { holes++; hole = d; }
      if (uint16_t(r.got[i].p.seq - r.got[i - 1].p.seq) != 1) CHECK(false, "seq");
    }
    for (auto& g : r.got) { const double t = g.p.t_ms / 1000.; if (t > 32) worst = fmax(worst, fabs(rollOf(g.p.s[0]) - sine(t - 3))); }
    printf("processor stops for 1.2 s: %d hole of %.0f ms, angle error 6 s later at most %.2f deg\n", holes, hole, worst);
    CHECK(holes == 1 && hole > 1150 && hole < 1350, "%d %f", holes, hole);
    CHECK(worst < 1.5, "%f", worst);
  }

  // Readings vanish without a flag: noticed, not turned into a wrong time for good
  {
    Rig r; r.chip.world = rolling; r.until(1); r.start(); r.until(20);
    r.chip.loseReadings = 10; r.until(40);
    double worst = 0;
    for (auto& g : r.got) { const double t = g.p.t_ms / 1000.; if (t > 28) worst = fmax(worst, fabs(rollOf(g.p.s[0]) - sine(t - 3))); }
    CHECK(r.fifo.trouble.uncounted == 1, "%u", r.fifo.trouble.uncounted);
    CHECK(worst < 1.5, "%f", worst);
  }

  // A word is missing: the axes must not shift
  {
    Rig r; r.chip.world = [](double) { return raw(0, 0, 0, 1); }; r.until(1); r.start(); r.until(5);
    r.chip.fifo.push_back(0); r.chip.fifo.pop_front(); r.chip.pattern = 1; r.until(8);
    CHECK(r.fifo.trouble.misaligned == 1, "%u", r.fifo.trouble.misaligned);
    for (auto& g : r.got) for (auto& s : g.p.s) CHECK(s.a[2] == 2049 && !s.a[0] && !s.g[0], "axes %d", s.a[2]);
  }

  // Supply gone for a moment, bus gone for a while: the settings come back. A range that changes on its own is noticed within 1 s, until then values are scaled wrongly
  {
    Rig r; r.chip.world = rolling; r.until(1); r.start(); r.until(10);
    r.chip.powerLoss(); r.until(20);
    CHECK(r.fifo.trouble.stalls == 1 && r.fifo.healthy(), "%u", r.fifo.trouble.stalls);
    CHECK(r.got.back().at > 19900000, "sends again");
    r.chip.dead = true; r.until(21);
    CHECK(!r.fifo.healthy(), "error is reported");
    const size_t n = r.got.size(); r.until(22);
    CHECK(r.got.size() == n, "nothing invented without a sensor");
    r.chip.dead = false; r.until(30);
    CHECK(r.fifo.healthy() && r.got.back().at > 29900000, "back");
    r.chip.r[0x10] = 0x60; r.until(32);                    // +-2 g
    CHECK(r.fifo.trouble.settings == 1 && r.chip.r[0x10] == 0x64, "range");
  }

  // Clocks: 32 bit of the phone run over, the processor's microseconds pass 2^32
  {
    Rig r; r.chip.world = rolling; r.chip.t = 4290000000; r.chip.next = r.chip.t; r.until(4291); r.start(0xFFFFF000u); r.until(4320);
    for (size_t i = 1; i < r.got.size(); i++) CHECK(fabs(uint32_t(r.got[i].p.t_ms - r.got[i - 1].p.t_ms) - 38.46) < 1.1, "%u", r.got[i].p.t_ms);
    CHECK(r.got.back().p.t_ms < 0x80000000u, "wrapped");
  }

  // The bytes: raw values go through unchanged, no word before a complete window, every field at its old place
  {
    Core c; c.streaming = true; std::vector<ImuPacket> p;
    const Raw v = {{-32768, 1, 32767}, {-1, 2049, -32767}};
    for (int i = 0; i < 416; i++) c.add(v, 1000000 + int64_t(i * kPeriodUs), kPeriodUs, i == 0, [&](const ImuPacket& x) { p.push_back(x); });
    CHECK(p.size() == 26, "%zu", p.size());
    CHECK(!(p[0].flags & FL_VIB) && !(p[5].flags & FL_VIB) && p[7].flags & FL_VIB, "word only with a window");
    uint8_t b[88]; memcpy(b, &p[1], 88);
    CHECK(b[0] == 1 && b[1] == 0 && (b[2] | b[3] << 8 | b[4] << 16) == 1038 && b[7] == 4, "head");
    const uint8_t tail[12] = {0xFF, 0xFF, 0x01, 0x08, 0x01, 0x80, 0x00, 0x80, 0x01, 0x00, 0xFF, 0x7F};
    for (int s = 0; s < 4; s++) CHECK(!memcmp(b + 8 + s * 20 + 8, tail, 12), "sample %d", s);
  }

  // Vibration word: the same shaking through the M5 path at 400 Hz and here
  {
    double sum = 0, count = 0, high = 0; int n = 0;
    for (double f : {15., 25., 40., 60., 90.}) for (double g : {.05, .2, .6}) {
      ::Vibration old; mos416::Vibration now; double a = 0, b = 0, ca = 0, cb = 0;
      for (int i = 0; i < 4000; i++) { old.add(1 + g * sin(2 * M_PI * f * i / 400 + .3)); if (i % 100 == 99) a += old.word & 255, ca += old.word >> 8; }
      for (int i = 0; i < 4160; i++) { now.add(1 + g * sin(2 * M_PI * f * i / 416 + .3)); if (i % 104 == 103) b += now.word & 255, cb += now.word >> 8; }
      const double d = fabs(b / a - 1), e = fabs(cb - ca) / 40 / 4;
      if (a > 400) sum += d, n++, high = fmax(high, d);     // below strength 10 of 255 rounding decides count = fmax(count, e);
      CHECK(d < .03 || fabs(b - a) <= 40, "%.0f Hz %.2f g: %f vs %f", f, g, a / 40, b / 40);
      CHECK(e < 1.1, "crossings %f %f", ca / 160, cb / 160);
    }
    printf("vibration word against 400 Hz: strength %.1f %% apart on average, %.1f %% at most, crossings at most %.1f\n", 100 * sum / n, 100 * high, count);
  }

  // Commands
  {
    Core c; uint8_t b[2] = {0x10, 208};
    CHECK(c.command(b, 2, 0) == Ask::nothing && !c.streaming, "another rate is ignored as in 2.2 and 2.3");
    b[0] = 6; CHECK(c.command(b, 1, 0) == Ask::sleep, "sleep");
    b[0] = 1; c.command(b, 1, 0); b[0] = 6; CHECK(c.command(b, 1, 0) == Ask::nothing, "never asleep while recording");
    b[0] = 4; c.command(b, 1, 0); CHECK(c.state() == ST_BIAS_CAL, "state");
    c.disconnected(); CHECK(!c.streaming, "disconnected");
  }
  printf(bad ? "%d checks FAILED\n" : "core416 ok\n", bad);
  return bad != 0;
}
