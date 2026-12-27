// Host tests of driver, radio queue and plan. Everything here is a model on a computer, no sensor was involved.
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>
#include "chip.h"
#include "../src/outbox.h"
#include "../src/plan.h"
using namespace a1;
using mos::kDeg;

static int bad = 0;
#define CHECK(x, ...) do { if (!(x)) { bad++; printf("FAILED line %d: %s   ", __LINE__, #x); printf(__VA_ARGS__); puts(""); } } while (0)

static int16_t q(double v) { return int16_t(lround(fmax(-32768, fmin(32767, v)))); }
static Raw raw(double wx, double ax, double ay, double az) { return {{q(wx / .07), 0, 0}, {q(ax / .000488), q(ay / .000488), q(az / .000488)}}; }
static double sine(double t) { return 45 * sin(2 * M_PI * .4 * t); }
static Raw rolling(double t) {
  const double x = t < 3 ? 0 : sine(t - 3), w = t < 3 ? 0 : 45 * 2 * M_PI * .4 * cos(2 * M_PI * .4 * (t - 3));
  return raw(w, 0, sin(x * M_PI / 180), cos(x * M_PI / 180));
}
static Raw lying(double) { return raw(0, 0, 0, 1); }
static double rollOf(const ImuSample& s) {
  const double a = s.q[0], b = s.q[1], c = s.q[2], d = s.q[3];
  return atan2(2 * (a * b + c * d), a * a - b * b - c * c + d * d) / kDeg;
}

struct Got { int64_t at; ImuPacket p; };
struct Rig {
  Chip chip;
  Core core;
  Sensor<Chip> sensor{chip};
  std::vector<Got> got;
  std::mt19937 rnd{7};
  int64_t blockedUntil = 0;
  int lateUs = 300;                                       // until the processor gets to it
  explicit Rig(Raw (*world)(double) = rolling, double odr = 416.67) { chip.world = world; chip.odr = odr; }
  void until(double s) {
    const int64_t end = int64_t(s * 1e6);
    int64_t poll = chip.t + 50000;
    while (chip.t < end) {
      chip.run(chip.t + 50);
      if (chip.t < blockedUntil || (!chip.line() && chip.t < poll)) continue;
      chip.run(chip.t + rnd() % (lateUs + 1));
      sensor.service(core, [&](const ImuPacket& p) { got.push_back({chip.t, p}); });
      poll = chip.t + 50000;
    }
  }
  void start() {
    const uint32_t ms = uint32_t(chip.t / 1000);
    uint8_t s[5] = {3, uint8_t(ms), uint8_t(ms >> 8), uint8_t(ms >> 16), uint8_t(ms >> 24)}, go = 1;
    core.command(s, 5, ms); core.command(&go, 1, 0);
  }
  double worst(double from) {
    double w = 0;
    for (auto& g : got) for (int j = 0; j < 4; j++) { const double t = g.p.t_ms / 1000. + j / 104.; if (t > from) w = fmax(w, fabs(rollOf(g.p.s[j]) - sine(t - 3))); }
    return w;
  }
  // Longest distance of two packets beyond the regular 38.46 ms, and how many there are.
  double hole(int& n) {
    double h = 0; n = 0;
    for (size_t i = 1; i < got.size(); i++) { const double d = got[i].p.t_ms - double(got[i - 1].p.t_ms); if (d > 41) { n++; h = fmax(h, d); } }
    return h;
  }
  uint32_t troubles() const { const Trouble& t = sensor.trouble; return t.bus + t.overruns + t.uncounted + t.stalls + t.settings + t.frozen + t.tags; }
};

int main() {
  // Any oscillator within 7 %, the time stamp before or after its values: 104 values per second of the crystal, times and angles right
  for (double off : {-.07, -.02, 0., .02, .07}) for (bool first : {false, true}) {
    Rig r(rolling, 416.67 * (1 + off)); r.chip.timeFirst = first;
    r.until(1); r.start(); r.until(61);
    const double span = (r.got.back().p.t_ms - r.got.front().p.t_ms) / 1000., rate = (r.got.size() - 1) * 4 / span, w = r.worst(5);
    double late = 0; for (auto& g : r.got) late = fmax(late, g.at / 1000. - g.p.t_ms - 3000 / 104.);
    if (!first) printf("oscillator %+3.0f %%: %.3f values/s, period %.2f us, largest angle error %.2f deg, newest value at most %.1f ms old when handed on\n", off * 100, rate, r.sensor.clock.period(), w, late);
    CHECK(fabs(rate - 104) < .02, "%f", rate);
    CHECK(fabs(r.sensor.clock.period() * r.chip.odr / 1e6 - 1) < 3e-4, "period");
    CHECK(w < 1, "%f deg", w);
    CHECK(late < 20, "%f ms", late);
    CHECK(r.troubles() == 0, "%u", r.troubles());
  }

  // Cooling down: the oscillator drifts 2 %, the processor is often late
  {
    Rig r; r.lateUs = 4000; r.until(1); r.start();
    for (int s = 2; s < 100; s++) { r.chip.odr = 416.67 * (1 + .02 * s / 100); r.until(s); }
    printf("drift 2 %% in 100 s, processor up to 4 ms late: largest angle error %.2f deg\n", r.worst(5));
    CHECK(r.worst(5) < 1.2 && r.troubles() == 0, "%f", r.worst(5));
  }

  // Processor busy. 0.4 s are still in the FIFO, 1.2 s are not: one hole of the right size, and the time is right directly behind it
  for (bool first : {false, true}) {
    Rig r; r.chip.timeFirst = first; r.until(1); r.start(); r.until(20);
    int n;
    r.blockedUntil = 20400000; r.until(25);
    r.hole(n); CHECK(!n && !r.troubles(), "0.4 s fit");
    r.blockedUntil = 26200000; r.until(40);
    const double h = r.hole(n);
    printf("processor stops for 1.2 s: %d hole of %.0f ms, angle error from 2 s behind it at most %.2f deg\n", n, h, r.worst(28.2));
    CHECK(r.sensor.trouble.overruns == 1 && n == 1 && h > 550 && h < 750, "%d %f", n, h);
    CHECK(r.worst(32) < 1.5, "%f", r.worst(32));
    double wrong = 0;                                     // angular rate against the time in the packet: is the clock right at once?
    for (auto& g : r.got) if (g.p.t_ms > 25500 && g.p.t_ms < 28000) for (int j = 0; j < 4; j++) {
      const double t = g.p.t_ms / 1000. + j / 104. - 3;
      wrong = fmax(wrong, fabs(g.p.s[j].g[0] * .07 - 45 * 2 * M_PI * .4 * cos(2 * M_PI * .4 * t)));
    }
    CHECK(wrong < 2, "rate %f deg/s", wrong);             // 1 ms is 0.3 deg/s here
  }

  // Readings or single words vanish without a flag, also a multiple of four. Never values on the wrong axis or at the wrong time
  for (int lost : {1, 3, 4, 8, 40}) for (bool first : {false, true}) {
    Rig r; r.chip.timeFirst = first; r.until(1); r.start(); r.until(20);
    r.chip.loseReadings = lost; r.until(30);
    // nothing at all for longer than 50 ms counts as a sensor that stopped
    CHECK(r.troubles() == 1 && (lost == 40 ? r.sensor.trouble.stalls : r.sensor.trouble.uncounted) == 1, "%d readings: %u", lost, r.troubles());
    CHECK(r.worst(5) < (lost < 40 ? 2 : 60) && r.worst(26) < 1.5, "%d readings: %f %f", lost, r.worst(5), r.worst(26));
    CHECK(fabs(r.sensor.clock.period() * r.chip.odr / 1e6 - 1) < 3e-4, "period");
  }
  for (int lost = 1; lost < 12; lost++) for (bool first : {false, true}) {
    Rig r(lying); r.chip.timeFirst = first; r.until(1); r.start(); r.until(5);
    r.chip.loseWords = lost; r.until(8);
    for (auto& g : r.got) for (auto& s : g.p.s) CHECK(abs(s.a[2] - 2049) <= 1 && abs(s.a[0]) <= 1 && abs(s.g[0]) <= 1, "axes after %d words: %d", lost, s.a[2]);
    CHECK(r.got.back().at > 7900000, "goes on");
  }

  // Random faults, many seeds: nothing is ever invented, times only go forward
  for (int seed = 1; seed <= 40; seed++) {
    Rig r; r.rnd.seed(seed); r.until(1); r.start();
    for (double s = 3; s < 30; s += .5) {
      switch (r.rnd() % 8) {
        case 0: r.chip.loseReadings = r.rnd() % 30; break;
        case 1: r.chip.loseWords = r.rnd() % 30; break;
        case 2: r.blockedUntil = r.chip.t + r.rnd() % 1000000; break;
        case 3: r.chip.dead = true; r.until(s + .1); r.chip.dead = false; break;
      }
      r.until(s + .5);
    }
    r.until(40);
    for (size_t i = 1; i < r.got.size(); i++) {
      CHECK(uint16_t(r.got[i].p.seq - r.got[i - 1].p.seq) == 1, "seq");
      CHECK(r.got[i].p.t_ms - r.got[i - 1].p.t_ms > 36 && r.got[i].p.t_ms - r.got[i - 1].p.t_ms < 5000, "seed %d: %u", seed, r.got[i].p.t_ms - r.got[i - 1].p.t_ms);
      // 28.85 ms to the last value, which may stand half a reading before its place on the grid, and whole ms
      CHECK(r.got[i].at / 1000. - r.got[i].p.t_ms > 27.1, "seed %d: value from the future, %f at %.3f", seed, r.got[i].at / 1000. - r.got[i].p.t_ms, r.got[i].at / 1e6);
    }
    CHECK(r.sensor.healthy() && r.worst(38) < 1.5, "seed %d: %f", seed, r.worst(38));
  }

  // Supply gone, bus gone, sensor stuck, range changed: noticed, reported, repaired
  {
    Rig r; r.until(1); r.start(); r.until(10);
    r.chip.powerLoss(); r.until(20);
    CHECK(r.sensor.trouble.stalls == 1 && r.sensor.healthy() && r.got.back().at > 19900000, "%u", r.sensor.trouble.stalls);
    r.chip.dead = true; r.until(21);
    CHECK(!r.sensor.healthy(), "error is reported");
    const size_t n = r.got.size(); r.until(22);
    CHECK(r.got.size() == n, "nothing invented without a sensor");
    r.chip.dead = false; r.until(30);
    CHECK(r.sensor.healthy() && r.got.back().at > 29900000, "back");
    r.chip.r[0x10] = 0x60; r.until(32);                    // +-2 g
    CHECK(r.sensor.trouble.settings == 1 && r.chip.r[0x10] == 0x64, "range");
    r.chip.world = lying; r.chip.stuck = true; r.until(33);
    CHECK(r.sensor.trouble.frozen > 0, "stuck");
    r.until(35);
    for (double s = 35; s < 38; s += .01) { r.until(s); CHECK(!r.sensor.healthy(), "a restart alone proves nothing, %f", s); }
    r.chip.stuck = false; r.until(40);
    CHECK(r.sensor.healthy() && r.got.back().at > 39900000, "back");
    r.chip.loseReadings = 1 << 30; r.until(43);
    for (double s = 43; s < 46; s += .01) { r.until(s); CHECK(!r.sensor.healthy(), "no readings, %f", s); }
  }
  // Nobody knows how long the gyro needs after a start
  for (int ms : {0, 80, 120, 300, 800}) {
    Rig r; r.chip.gyroLateMs = ms; r.until(1.5); r.start(); r.until(10);
    CHECK(r.sensor.healthy() && r.sensor.trouble.stalls == 0 && r.worst(6) < 1.5, "gyro %d ms late: %u stalls, %f", ms, r.sensor.trouble.stalls, r.worst(6));
  }

  // Time stamp of the chip and clocks of processor and phone run over
  {
    Rig r; r.chip.stamp = 0xFFFFFFFFu - 40000 * 5; r.chip.t = 4290000000; r.chip.next = double(r.chip.t);
    r.until(4291); r.start(); r.until(4320);
    int n; r.hole(n);
    CHECK(!n && !r.troubles(), "%d %u", n, r.troubles());
  }

  // Watching: gyro and FIFO off, the line rises when the boot is moved, then it measures again
  {
    Rig r(lying); r.until(2);
    r.sensor.moving = false; r.until(3); CHECK(!r.sensor.moving, "noise is no movement");
    r.chip.world = [](double) { return raw(4, 0, 0, 1); }; r.until(3.2); CHECK(r.sensor.moving, "turning slowly is one");
    r.chip.world = lying;
    CHECK(r.sensor.watch() && r.sensor.watching() && !r.chip.measuring() && !r.chip.level(), "watch");
    CHECK(r.chip.r[0x11] == 0 && r.chip.r[0x0A] == 0, "gyro off, FIFO off");
    r.chip.run(5000000); CHECK(!r.chip.line() && r.sensor.moved() == 0, "still, and switching on is no movement");
    r.chip.moveAt = 6; r.chip.run(6100000); CHECK(r.chip.line(), "moved");
    r.chip.run(7000000); CHECK(r.sensor.moved() == 1 && !r.chip.line(), "read once, line down");
    r.start(); r.until(10); CHECK(r.sensor.healthy() && r.got.size() > 50, "measures again");
    r.sensor.watch(); r.chip.powerLoss(); CHECK(!r.sensor.watching(), "a watcher that lost its settings would never wake");
    CHECK(r.sensor.off() && !r.chip.r[0x10] && !r.chip.r[0x11], "off");
  }

  // Radio queue: nothing old, the newest first after a silent link, never more than three on their way
  {
    Outbox o; ImuPacket p{}; int64_t t = 0; uint16_t next = 0;
    auto make = [&] { p.seq = next++; o.push(p, t); t += 38462; };
    for (int i = 0; i < 100; i++) { make(); const ImuPacket* x = o.next(t); CHECK(x && x->seq == i, "order"); o.handed(); o.sent(); }
    int handed = 0;
    for (int i = 0; i < 26; i++) { make(); while (o.next(t)) { o.handed(); handed++; } }        // 1 s of silence
    CHECK(handed == Outbox::kInRadio, "%d", handed);
    for (int i = 0; i < Outbox::kInRadio; i++) o.sent();
    int64_t oldest = 0; int last = -1;
    while (const ImuPacket* x = o.next(t)) { CHECK(x->seq > last, "order"); last = x->seq; oldest = oldest ? oldest : t - x->seq * 38462LL; o.handed(); o.sent(); }
    CHECK(last == next - 1 && oldest <= Outbox::kMaxAgeUs, "%d %lld", last, (long long)oldest);
    CHECK(o.dropped >= 17, "%u", o.dropped);
    for (int i = 0; i < 20; i++) make();
    o.clear(); CHECK(!o.next(t), "nothing of an old connection");
  }

  // Plan
  {
    Plan p(0);
    CHECK(p.update(29000, false, false) == Mode::live && p.update(31000, false, false) == Mode::rest, "alone");
    CHECK(p.update(40000, true, false) == Mode::live, "connected");
    p.moved(100000); CHECK(p.update(279000, true, false) == Mode::live && p.update(281000, true, false) == Mode::sleep, "still for 3 min");
    p.moved(300000); CHECK(p.update(300001, false, false) == Mode::live, "woken"); CHECK(p.update(330001, false, false) == Mode::rest, "alone again");
    CHECK(p.update(900000, true, true) == Mode::live, "never asleep while recording");
    p.stopped(900000); CHECK(p.update(901000, true, false) == Mode::live, "the three minutes begin again");
    for (int i = 0; i < 4; i++) p.battery(0, 3300);
    p.battery(0, 3510); p.battery(0, 3300); p.battery(0, 0); CHECK(p.update(901000, true, true) == Mode::live, "a dip or a failed measurement is not empty");
    for (int i = 0; i < 5; i++) p.battery(0, 3490);
    CHECK(p.update(901000, true, true) == Mode::empty, "empty also while recording");
    p.moved(902000); p.sleepNow(); for (int i = 0; i < 9; i++) p.battery(0, 3600);
    CHECK(p.update(902000, false, false) == Mode::empty, "a relieved battery is not a charged one");
    for (int i = 0; i < 5; i++) p.battery(903000, 3700);
    CHECK(p.update(903000, false, false) == Mode::live, "charged");
    p.sleepNow(); p.cannotSleep(904000); CHECK(p.update(904000, false, false) == Mode::live, "a dead motion sensor would never wake it");
    Cell c; CHECK(c.value() == 0, "nothing measured"); for (int v : {3700, 0, 3710, 9000, 3300}) c.add(v); CHECK(c.value() == 3700, "%d", c.value());
    Plan b(0); for (int i = 0; i < 599; i++) b.battery(0, 0); CHECK(b.mode == Mode::live, "blind for a while"); b.battery(0, 0); CHECK(b.mode == Mode::empty, "blind for ten minutes");
    CHECK(kEmptyMv * .958 > 3310, "stops above the highest voltage at which the A1.2 still refuses to charge");
    CHECK(percent(3500) == 0 && percent(3800) == 50 && percent(4200) == 100 && percent(0) == 0, "percent");
    Plan w(0xFFFFFF00u); CHECK(w.update(0xFFFFFF00u + 1000, false, false) == Mode::live && w.update(0xFFFFFF00u + 31000, false, false) == Mode::rest, "49 days");
  }
  printf(bad ? "%d checks FAILED\n" : "a1 ok\n", bad);
  return bad != 0;
}
