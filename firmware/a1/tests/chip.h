// An LSM6DSOX on a computer, as far as lsm6dsox.h uses it. Written from ST's register names and descriptions, not from a chip. Used by the
// host tests and inside the simulated board (tests/radio), so it needs no standard library.
#pragma once
#include "../src/lsm6dsox.h"

struct Chip {
  mos416::Raw (*world)(double) = nullptr;     // true time in s -> what the sensor would read
  double odr = 416.67;                        // what its oscillator makes of 416 Hz; its time stamp runs along
  int64_t t = 0;                              // crystal clock of the processor, us
  int busUs = 25, busPerByteUs = 1;           // 1 us per byte: SPI at 8 MHz
  bool dead = false, timeFirst = false;       // no answer; does the time stand before or after the values of its reading? Not known
  bool stuck = false;                         // the same values for ever
  int gyroLateMs = 0;                         // from switching on to the first word of the gyro
  int loseReadings = 0, loseWords = 0;        // faults that no flag shows
  double next = 0, moveAt = -1;               // moveAt: true time in s at which the resting boot is moved
  long made = 0;
  uint32_t stamp = 0;
  uint8_t r[128] = {};

  Chip() { fresh(); }
  void fresh() { memset(r, 0, sizeof r); r[0x0F] = 0x6C; r[0x12] = 4; r[0x18] = 0xE0; clearFifo(); slot_ = 0; made = 0; }
  void powerLoss() { fresh(); stamp = 0; }
  bool measuring() const { return r[0x10] >> 4 == 6 && r[0x11] >> 4 == 6; }
  int level() const { return count_; }

  void run(int64_t to) {
    while (next <= double(to)) {
      if (r[0x19] & 0x20) stamp += 96;
      if (measuring() && (r[0x0A] & 7) == 6 && r[0x09] == 0x66) reading(next * 1e-6);
      else if (r[0x10] >> 4 && r[0x58] & 0x80 && fresh_) { fresh_ = false; r[0x1B] |= 8; }    // assumed: 0 g to 1 g is a step
      else if (r[0x10] >> 4 && r[0x58] & 0x80 && moveAt >= 0 && next * 1e-6 >= moveAt && next * 1e-6 < moveAt + .5) r[0x1B] |= 8;
      next += 1e6 / odr;
    }
    if (to > t) t = to;
  }
  bool line() const {
    const int mark = r[0x07] | (r[0x08] & 1) << 8;
    return !dead && ((r[0x0D] & 8 && mark && count_ >= mark) || (r[0x5E] & 0x20 && r[0x1B] & 8));
  }

  // ---- the bus
  int64_t micros() { return t; }
  void wait(int ms) { run(t + ms * 1000); }
  bool write(uint8_t a, uint8_t v) {
    run(t + busUs);
    if (dead) return true;                    // SPI: nobody notices
    if (a == 0x12 && v & 1) { const uint32_t s = stamp; fresh(); stamp = s; return true; }
    if (a == 0x0A && !(v & 7)) clearFifo();
    if (a == 0x11 && v) gyroOn_ = t;
    if (a == 0x10 && v && !r[a]) fresh_ = true;
    r[a] = v;
    return true;
  }
  bool read(uint8_t a, uint8_t* to, int n) {
    if (dead) { memset(to, 0xFF, n); run(t + busUs + n * busPerByteUs); return true; }
    if (a == 0x78) {
      for (int i = 0; i < n; i++) {
        if (i % 7 == 0) { if (count_) { memcpy(out_, fifo_[first_], 7); first_ = (first_ + 1) % 512; count_--; } else memset(out_, 0, 7); }
        to[i] = out_[i % 7];
      }
    } else {
      r[0x3A] = uint8_t(count_);
      r[0x3B] = uint8_t(count_ >> 8 | (over_ ? 0x48 : 0) | (count_ == 512 ? 0x20 : 0));
      for (int i = 0; i < n; i++) to[i] = r[(a + i) & 127];
      if (a <= 0x3B && a + n > 0x3B) over_ = false;
      if (a == 0x1B) r[0x1B] = 0;
    }
    run(t + busUs + n * busPerByteUs);
    return true;
  }

 private:
  void clearFifo() { first_ = count_ = 0; over_ = false; }
  void reading(double at) {
    mos416::Raw v = world ? world(at) : mos416::Raw{};
    // two steps of noise, or the sensor counts as frozen
    if (!stuck) for (int j = 0; j < 3; j++) { v.a[j] = noisy(v.a[j]); v.g[j] = noisy(v.g[j]); }
    const bool timed = (r[0x0A] >> 6) == 2 && made % 8 == 0;
    const int slot = slot_;
    slot_ = (slot_ + 1) & 3;
    made++;
    if (loseReadings > 0) { loseReadings--; return; }
    if (timed && timeFirst) time(slot);
    if (at * 1e6 >= gyroOn_ + gyroLateMs * 1000.) push(1, slot, v.g);
    push(2, slot, v.a);
    if (timed && !timeFirst) time(slot);
  }
  int16_t noisy(int16_t v) {
    seed_ = seed_ * 1664525 + 1013904223;
    const int d = int(seed_ >> 24) % 3 - 1;
    return v > 32000 || v < -32000 ? v : int16_t(v + d);
  }
  void time(int slot) { const int16_t w[3] = {int16_t(stamp), int16_t(stamp >> 16), 0}; push(4, slot, w); }
  void push(int kind, int slot, const int16_t* v) {
    if (loseWords > 0) { loseWords--; return; }
    if (count_ == 512) { first_ = (first_ + 1) % 512; count_--; over_ = true; }
    uint8_t* w = fifo_[(first_ + count_++) % 512];
    uint8_t tag = uint8_t(kind << 3 | slot << 1);
    w[0] = tag | (__builtin_popcount(tag) & 1);
    for (int j = 0; j < 3; j++) { w[1 + 2 * j] = uint8_t(v[j]); w[2 + 2 * j] = uint8_t(v[j] >> 8); }
  }
  uint8_t fifo_[512][7], out_[7];
  int first_ = 0, count_ = 0, slot_ = 0;
  bool over_ = false, fresh_ = false;
  int64_t gyroOn_ = 0;
  uint32_t seed_ = 1;
};
