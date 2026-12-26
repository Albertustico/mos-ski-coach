// A sensor of this kind on a computer: registers and FIFO of the LSM6DS3TR-C as far as lsm6ds3.h uses them. Written from ST's register
// names, not from a chip. The world hands in one reading per period of the sensor's own oscillator.
#pragma once
#include <deque>
#include <functional>
#include <map>
#include "../lsm6ds3.h"

struct Chip {
  std::function<mos416::Raw(double)> world;   // true time in s
  double odr = 416;                           // what its oscillator makes of 416 Hz
  int64_t t = 0;                              // crystal clock of the processor, us
  int depth = 2048;                           // words
  int busUs = 25, busPerByteUs = 1;           // 1 us per byte: SPI at 8 MHz
  bool dead = false;                          // no answer
  int loseReadings = 0;                       // a fault that no register shows
  std::map<uint8_t, uint8_t> r = fresh();
  std::deque<int16_t> fifo;
  bool overrun = false;
  int pattern = 0;
  double next = 0;
  long made = 0;

  static std::map<uint8_t, uint8_t> fresh() { return {{0x0F, 0x6A}, {0x12, 4}}; }
  void powerLoss() { r = fresh(); fifo.clear(); overrun = false; pattern = 0; }

  void run(int64_t to) {
    while (next <= double(to)) {
      if ((r[0x10] >> 4) == 6 && (r[0x11] >> 4) == 6 && (r[0x0A] & 7) == 6) {
        const mos416::Raw v = world(next * 1e-6);
        made++;
        if (loseReadings > 0) loseReadings--;
        else {
          for (int16_t x : v.g) fifo.push_back(x);
          for (int16_t x : v.a) fifo.push_back(x);
          while ((int)fifo.size() > depth) { fifo.pop_front(); overrun = true; pattern = (pattern + 1) % 6; }
        }
      }
      next += 1e6 / odr;
    }
    t = to;
  }
  bool watermark() const { return (int)fifo.size() >= mos416::kWatermark * mos416::kWords; }

  // ---- the bus
  int64_t micros() { return t; }
  void wait(int ms) { run(t + ms * 1000); }
  bool write(uint8_t a, uint8_t v) {
    run(t + busUs);
    if (dead) return false;
    if (a == 0x12 && v & 1) { powerLoss(); return true; }
    if (a == 0x0A && !(v & 7)) { fifo.clear(); overrun = false; pattern = 0; }
    r[a] = v;
    return true;
  }
  bool read(uint8_t a, uint8_t* to, int n) {
    if (dead) { run(t + busUs); return false; }
    if (a == 0x3E) {
      for (int i = 0; i < n; i += 2) {
        int16_t v = 0;
        if (!fifo.empty()) { v = fifo.front(); fifo.pop_front(); pattern = (pattern + 1) % 6; }
        to[i] = uint8_t(v); to[i + 1] = uint8_t(v >> 8);
      }
    } else {
      const int level = (int)fifo.size() & 2047;          // 2048 does not fit: a full FIFO reads as empty
      r[0x3A] = uint8_t(level);
      r[0x3B] = uint8_t(level >> 8 | (fifo.empty() ? 0x10 : 0) | (overrun ? 0x40 : 0) | (watermark() ? 0x80 : 0));
      r[0x3C] = uint8_t(pattern); r[0x3D] = 0;
      for (int i = 0; i < n; i++) to[i] = r[uint8_t(a + i)];
    }
    run(t + busUs + n * busPerByteUs);
    return true;
  }
};
