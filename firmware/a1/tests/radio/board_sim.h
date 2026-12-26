// The A1 as src/board.h, but with the simulated chip of tests/chip.h and for BabbleSim, which simulates the radio. Only for tests.
#pragma once
#include <stdlib.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/printk.h>
#include "bs_types.h"
#include "bs_tracing.h"
#include "bsim_args_runner.h"
#include "posix_native_task.h"
#include "chip.h"

namespace sim {
inline bool right;
// BabbleSim sets every number to NAN that is not given.
inline double odr, crystal, emptyAt, chargedAt, stillAt, moveAt, stuckAt;
inline void defaults() {
  if (isnan(odr)) odr = 416.67;
  if (isnan(crystal)) crystal = 0;
  if (isnan(moveAt)) moveAt = -1;
  for (double* never : {&emptyAt, &chargedAt, &stillAt, &stuckAt}) if (isnan(*never)) *never = 1e9;
}
inline double truth(double t) { return t * (1 + crystal * 1e-6); }     // the crystal of this sensor against true time

// Both boots roll by 45 degrees at 0.4 Hz from the 5th second on, after that they lie still from `still` on. In deg/s and g.
inline mos416::Raw world(double own) {
  const double t = truth(own), f = 2 * M_PI * .4;
  const bool on = t > 5 && t < stillAt;
  const double x = on ? 45 * sin(f * (t - 5)) * M_PI / 180 : 0, w = on ? 45 * f * cos(f * (t - 5)) : 0;
  const double g = 1 + .6 * sin(x) * sin(x);                           // 1.3 g at the apex, not the physics of a turn
  return {{int16_t(lround(w / .07)), 0, 0}, {0, int16_t(lround(g * sin(x) / .000488)), int16_t(lround(g * cos(x) / .000488))}};
}
#pragma GCC diagnostic ignored "-Wwrite-strings"
inline void options() {
  static bs_args_struct_t a[] = {
      {.option = "right", .name = "right", .type = 'b', .dest = &right, .descript = "sensor of the right boot"},
      {.option = "odr", .name = "Hz", .type = 'f', .dest = &odr, .descript = "true rate of the motion sensor"},
      {.option = "crystal", .name = "ppm", .type = 'f', .dest = &crystal, .descript = "error of the crystal, also give -xo_drift"},
      {.option = "empty", .name = "s", .type = 'f', .dest = &emptyAt, .descript = "from then on the cell has 3.38 V"},
      {.option = "charged", .name = "s", .type = 'f', .dest = &chargedAt, .descript = "from then on 4.05 V"},
      {.option = "still", .name = "s", .type = 'f', .dest = &stillAt, .descript = "from then on the boot lies still"},
      {.option = "move", .name = "s", .type = 'f', .dest = &moveAt, .descript = "then a sleeping boot is moved"},
      {.option = "stuck", .name = "s", .type = 'f', .dest = &stuckAt, .descript = "from then on the same values for ever"},
      ARG_TABLE_ENDMARKER};
  a[0].is_switch = true;
  bs_add_extra_dynargs(a);
}
}  // namespace sim
static void options_of_the_sensor() { sim::options(); }
NATIVE_TASK(options_of_the_sensor, PRE_BOOT_1, 5);

class Board {
 public:
  bool begin(void (*wake)()) {
    sim::defaults();
    wake_ = wake; self() = this;
    chip_.world = sim::world; chip_.odr = sim::odr; chip_.moveAt = sim::moveAt;
    k_timer_init(&timer_, [](k_timer*) { self()->tick(); }, nullptr);
    k_timer_start(&timer_, K_MSEC(1), K_MSEC(1));
    return true;
  }
  static bool right() { return sim::right; }
  uint8_t cause() const { return 0; }
  [[noreturn]] void restart() { k_panic(); CODE_UNREACHABLE; }
  void feed() {
    const double t = micros() * 1e-6;
    chip_.stuck = t > sim::stuckAt;
    if (chip_.measuring() != measuring_) { measuring_ = !measuring_; printk("X %.3f motion sensor %s\n", t, measuring_ ? "measures" : "rests"); }
  }
  bool read(uint8_t reg, uint8_t* to, int n) { chip_.run(micros()); return n <= 231 && chip_.read(reg, to, n); }
  bool write(uint8_t reg, uint8_t value) { chip_.run(micros()); return chip_.write(reg, value); }
  static int64_t micros() { return int64_t(k_ticks_to_us_floor64(k_uptime_ticks())); }
  static void wait(int ms) { k_msleep(ms); }
  bool line() const { return chip_.line(); }
  void arm() { armed_ = true; }
  int cell() {
    sim::defaults();
    const double t = micros() * 1e-6;
    return t > sim::chargedAt ? 4050 : t > sim::emptyAt ? 3380 : 3900;
  }

 private:
  static Board*& self() { static Board* b; return b; }
  void tick() { const unsigned key = irq_lock(); chip_.run(micros()); if (armed_ && chip_.line()) { armed_ = false; wake_(); } irq_unlock(key); }
  Chip chip_;
  k_timer timer_;
  void (*wake_)() = nullptr;
  volatile bool armed_ = false;
  bool measuring_ = false;
};
