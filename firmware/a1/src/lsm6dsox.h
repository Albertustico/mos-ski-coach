// Reads the FIFO of an LSM6DSOX and puts every reading on the crystal clock of the processor. Clock, attitude, offset and packets are the
// ones of ../core416, only the chip is another. The bus is a template:
//   bool read(uint8_t reg, uint8_t* to, int n);  bool write(uint8_t reg, uint8_t value);  int64_t micros();  void wait(int ms);
// Registers follow ST's public driver (github.com/STMicroelectronics/lsm6dsox-pid, see tests/against_st.cpp). Never run on a chip yet.
#pragma once
#include <stdlib.h>
#include "../../core416/clock.h"
#include "../../core416/core.h"

namespace a1 {

using mos416::Core;
using mos416::Raw;

namespace reg {
constexpr uint8_t FIFO_CTRL1 = 0x07, FIFO_CTRL2 = 0x08, FIFO_CTRL3 = 0x09, FIFO_CTRL4 = 0x0A, INT1_CTRL = 0x0D, WHO_AM_I = 0x0F,
                  CTRL1_XL = 0x10, CTRL2_G = 0x11, CTRL3_C = 0x12, CTRL4_C = 0x13, CTRL6_C = 0x15, CTRL9_XL = 0x18, CTRL10_C = 0x19,
                  WAKE_UP_SRC = 0x1B, OUT_TEMP_L = 0x20, FIFO_STATUS1 = 0x3A, TAP_CFG0 = 0x56, TAP_CFG2 = 0x58, WAKE_UP_THS = 0x5B,
                  WAKE_UP_DUR = 0x5C, MD1_CFG = 0x5E, FIFO_DATA_OUT_TAG = 0x78;
constexpr uint8_t ID = 0x6C;
constexpr uint8_t OVER_RUN = 0x48;                       // in FIFO_STATUS2: now, or since the last look
constexpr uint8_t WOKE = 0x08;                           // in WAKE_UP_SRC
}
enum Tag : uint8_t { kEmpty = 0, kGyro = 1, kAccel = 2, kTemperature = 3, kTime = 4, kChange = 5 };

constexpr int kWordBytes = 7, kDepth = 512;              // tag, then six bytes; 3 kB
constexpr int kWatermark = 8;                            // words, about four readings: the line rises about 100 times per second
constexpr int kTicks = 96;                               // of the chip's time stamp per reading: 40 kHz and 416.7 Hz come from one oscillator

struct Setting { uint8_t reg, value; };
constexpr Setting kCommon[] = {
    {reg::CTRL3_C, 0x44},                                // a value is never half old, half new; addresses count on; line high when active
    {reg::CTRL4_C, 0x04},                                // SPI only
    {reg::CTRL9_XL, 0xE2},                               // no I3C
};
constexpr Setting kMeasure[] = {
    {reg::CTRL10_C, 0x20},                               // time stamp on
    {reg::CTRL1_XL, 0x64},                               // 416 Hz, +-16 g
    {reg::CTRL2_G, 0x6C},                                // 416 Hz, +-2000 deg/s
    {reg::FIFO_CTRL1, kWatermark}, {reg::FIFO_CTRL2, 0},
    {reg::FIFO_CTRL3, 0x66},                             // every reading of both
    {reg::INT1_CTRL, 0x08},                              // watermark
    {reg::FIFO_CTRL4, 0x86},                             // with the time of every 8th reading; new readings replace the oldest
};
// Only the accelerometer, at low power. The line rises when a boot is moved and stays up until WAKE_UP_SRC was read.
constexpr Setting kWatch[] = {
    {reg::CTRL6_C, 0x10},                                // accelerometer without high performance
    {reg::TAP_CFG0, 0x41},                               // hold the line, reading clears it
    {reg::WAKE_UP_DUR, 0x10}, {reg::WAKE_UP_THS, 5},     // 5/256 of 2 g = 39 mg, firmware 2.x wakes at 35 mg
    {reg::TAP_CFG2, 0x80}, {reg::CTRL1_XL, 0x20},        // 26 Hz, +-2 g
    {reg::MD1_CFG, 0x20},                                // the line comes last, see watch()
};

struct Trouble { uint32_t bus = 0, overruns = 0, uncounted = 0, stalls = 0, settings = 0, frozen = 0, tags = 0; };

// Puts the words of the FIFO together to readings and numbers them on. Every word says to which reading it belongs (0...3, then again 0),
// and every 8th reading carries the time of the chip. So missing readings are noticed, and after a hole the number is known again.
class Words {
 public:
  bool numbered = false;                                 // `index` can be trusted
  int64_t index = -1;
  uint32_t missing = 0, odd = 0;

  template <class Got> bool add(const uint8_t* w, Got&& got) {
    const int kind = w[0] >> 3, slot = w[0] >> 1 & 3;
    if (kind == kEmpty) return false;
    if (kind != kGyro && kind != kAccel && kind != kTime) { if (kind > kChange) odd++; return true; }
    if (!open_ || slot != slot_) {
      const int step = open_ ? (slot - slot_) & 3 : 1;
      if (step != 1 && numbered) missing += step - 1;
      index += step;
      open_ = true; slot_ = slot; have_ = 0;
    }
    if (kind == kTime) { time(uint32_t(w[1]) | uint32_t(w[2]) << 8 | uint32_t(w[3]) << 16 | uint32_t(w[4]) << 24); return true; }
    int16_t* to = kind == kGyro ? raw_.g : raw_.a;
    for (int j = 0; j < 3; j++) to[j] = int16_t(w[1 + 2 * j] | w[2 + 2 * j] << 8);
    have_ |= kind;
    if (have_ == 3) { have_ = 4; if (numbered) got(raw_, index); }
    return true;
  }
  // Words were overwritten. Until the next time stamp nobody knows how many.
  void lose() { numbered = false; open_ = false; }

 private:
  void time(uint32_t t) {
    if (timed_) {
      const int64_t n = timedIndex_ + (int64_t(t - time_) + kTicks / 2) / kTicks;
      if (numbered && n != index) missing += n > index ? uint32_t(n - index) : 1;
      if (!numbered || n != index) index = n;
    }
    numbered = timed_ = true;
    time_ = t; timedIndex_ = index;
  }
  Raw raw_ = {};
  bool open_ = false, timed_ = false;
  int slot_ = 0, have_ = 0;
  uint32_t time_ = 0;
  int64_t timedIndex_ = 0;
};

template <class Bus> class Sensor {
 public:
  Trouble trouble;
  mos416::SampleClock clock;
  uint8_t id = 0;
  bool moving = false;                                   // set when the boot is moved, whoever reads it clears it
  int64_t longestPause = 0;                              // between two looks at the FIFO, us
  explicit Sensor(Bus& bus) : bus_(bus) {}

  // The status of the app says "sensor error" as long as this is false. Only readings that were handed on prove a sensor, not that it
  // could be started again.
  bool healthy() const { return wanted_ && failures_ < 5 && bus_.micros() - given_ < kSilent; }

  // Call at every interrupt, and also at least every 100 ms: a sensor that has stopped raises no interrupt.
  template <class Send> void service(Core& core, Send&& send) {
    if (!wanted_) { wanted_ = true; given_ = bus_.micros(); }
    if (!running_ && !start()) return;
    uint8_t s[2];
    const bool read = bus_.read(reg::FIFO_STATUS1, s, 2);
    const int64_t now = bus_.micros();                   // after the status: what it counts was there by now
    if (!read) { fail(); return; }
    if (now - looked_ > longestPause) longestPause = now - looked_;
    looked_ = now;
    int n = s[0] | (s[1] & 3) << 8;
    if (n > kDepth) n = kDepth;
    if (s[1] & reg::OVER_RUN) { trouble.overruns++; hole_ = true; words_.lose(); }
    if (!n) {
      if (now - fed_ > (begun_ ? 50000 : kSettle)) { trouble.stalls++; running_ = false; }
      return;
    }
    constexpr int kBurst = 32;
    for (int i = 0; i < n; i += kBurst)
      if (!bus_.read(reg::FIFO_DATA_OUT_TAG, buffer_ + i * kWordBytes, (n - i < kBurst ? n - i : kBurst) * kWordBytes)) {
        fail(); hole_ = true; words_.lose();             // nobody knows how much was taken
        return;
      }
    failures_ = 0;

    // Once to count, so that the clock knows the newest reading before the first one is handed on, then for good.
    Words count = words_;
    int64_t newest = -1;
    for (int i = 0; i < n && count.add(buffer_ + i * kWordBytes, [&](const Raw&, int64_t k) { newest = k; }); i++) {}
    if (newest >= 0) {
      fed_ = now; begun_ = true;
      if (!clock.seen(newest, now)) { trouble.uncounted++; restart(); return; }
    } else if (now - fed_ > (begun_ ? 100000 : kSettle)) { trouble.stalls++; running_ = false; return; }
    const uint32_t missing = words_.missing, odd = words_.odd;
    for (int i = 0; i < n; i++) {
      const uint32_t before = words_.missing;
      if (!words_.add(buffer_ + i * kWordBytes, [&](const Raw& r, int64_t k) {
            if (memcmp(&r, &last_, sizeof r)) same_ = 0; else same_++;
            last_ = r;
            for (int j = 0; j < 3; j++)                  // 30 mg or 3 deg/s, as in firmware 2.x, but against an earlier reading
              if (abs(r.a[j] - still_.a[j]) > 61 || abs(r.g[j] - still_.g[j]) > 43) { moving = true; still_ = r; }
            if (k < skip_ || !clock.ready()) return;
            given_ = now;
            core.add(r, clock.at(k), clock.period(), hole_, send);
            hole_ = false;
          })) break;
      if (words_.missing != before) hole_ = true;
    }
    if (words_.missing != missing) trouble.uncounted++;
    trouble.tags += words_.odd - odd;
    // Its noise is several steps, so a sensor that works never repeats all six values for a tenth of a second.
    if (same_ >= 40) { trouble.frozen++; running_ = false; return; }
    if (now - checked_ > 1000000) { checked_ = now; look(core); }
  }

  // Sleeps and raises the line when the boot is moved. False: ask again later.
  bool watch() {
    wanted_ = false;
    if (!prepare()) return false;
    for (const Setting& s : kWatch) {
      // The first values after switching on are a step of their own. Whatever it raised is cleared before the line is connected.
      if (s.reg == reg::MD1_CFG) { bus_.wait(200); if (moved() < 0) { fail(); return false; } }
      if (!bus_.write(s.reg, s.value)) { fail(); return false; }
    }
    if (!stands(kWatch)) { fail(); return false; }
    return true;
  }
  bool watching() { return stands(kWatch); }
  // 1: was moved, 0: not, -1: no answer. Lowers the line.
  int moved() { uint8_t v; return bus_.read(reg::WAKE_UP_SRC, &v, 1) ? (v & reg::WOKE ? 1 : 0) : -1; }
  // Both sensors off, for an empty battery.
  bool off() { wanted_ = false; return prepare(); }

 private:
  static constexpr int64_t kSettle = 1000000, kSilent = 2000000;   // us: from a start to the first reading; without any until it is an error
  // A reset switches both sensors and the FIFO off.
  bool prepare() {
    running_ = false; hole_ = true;
    if (!bus_.read(reg::WHO_AM_I, &id, 1) || id != reg::ID || !bus_.write(reg::CTRL3_C, 1)) { fail(); return false; }
    bus_.wait(10);
    return put(kCommon);
  }
  template <int N> bool put(const Setting (&set)[N]) {
    for (const Setting& s : set) if (!bus_.write(s.reg, s.value)) { fail(); return false; }
    if (!stands(set)) { fail(); return false; }
    return true;
  }
  template <int N> bool stands(const Setting (&set)[N]) {
    for (const Setting& s : set) {
      uint8_t v = 0;
      if (!bus_.read(s.reg, &v, 1) || v != s.value) return false;
    }
    return true;
  }
  bool start() {
    if (!prepare() || !put(kMeasure)) return false;
    restart();
    fed_ = checked_ = looked_ = bus_.micros();
    begun_ = false;
    same_ = 0;
    failures_ = 0;
    return running_ = true;
  }
  void restart() {
    hole_ = true;
    words_ = Words();
    clock.forget();
    skip_ = 42;                                          // 0.1 s: the first values after switching on are not settled
  }
  void fail() { trouble.bus++; if (++failures_ >= 5) running_ = false; }

  // Once per second. A sensor that lost its supply for a moment comes back with another range.
  void look(Core& core) {
    if (!stands(kCommon) || !stands(kMeasure)) { trouble.settings++; running_ = false; return; }
    uint8_t b[2];
    if (!bus_.read(reg::OUT_TEMP_L, b, 2)) return;
    const float t = int16_t(b[0] | b[1] << 8) / 256.f + 25;
    if (t >= -40 && t <= 100) core.temperature = t;
  }

  Bus& bus_;
  Words words_;
  Raw last_ = {}, still_ = {};
  bool running_ = false, hole_ = true;
  bool wanted_ = false, begun_ = false;                  // is it to measure; did a reading come since the start
  int failures_ = 0, same_ = 0;
  int64_t skip_ = 0, fed_ = 0, checked_ = 0, looked_ = 0, given_ = 0;
  uint8_t buffer_[kDepth * kWordBytes];
};

}  // namespace a1
