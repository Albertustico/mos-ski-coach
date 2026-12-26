// Reads the FIFO of an LSM6DS3TR-C (and register compatible ST sensors) without losing or mixing up readings. The bus is a template:
//   bool read(uint8_t reg, uint8_t* to, int n);  bool write(uint8_t reg, uint8_t value);  int64_t micros();  void wait(int ms);
// Register addresses and fields follow ST's public driver (github.com/STMicroelectronics/lsm6ds3tr-c-pid). Never run on a chip yet.
#pragma once
#include "clock.h"
#include "core.h"

namespace mos416 {

namespace reg {
constexpr uint8_t FIFO_CTRL1 = 0x06, FIFO_CTRL5 = 0x0A, INT1_CTRL = 0x0D, WHO_AM_I = 0x0F, CTRL1_XL = 0x10, CTRL2_G = 0x11, CTRL3_C = 0x12,
                  OUT_TEMP_L = 0x20, FIFO_STATUS1 = 0x3A, FIFO_DATA_OUT_L = 0x3E;
constexpr uint8_t ID = 0x6A;
constexpr uint8_t OVER_RUN = 0x40, FULL_SOON = 0x20;     // in FIFO_STATUS2
constexpr uint8_t CONTINUOUS = 0x36;                     // 416 Hz into the FIFO, new readings replace the oldest
}

constexpr int kWords = 6;                                // gyro x y z, accel x y z
constexpr int kWatermark = 4;                            // readings: the interrupt line rises about 104 times per second

struct Setting { uint8_t reg, value; };
constexpr Setting kSettings[] = {
    {reg::CTRL3_C, 0x44},                                // a value is never half old, half new; addresses count on
    {reg::CTRL1_XL, 0x64},                               // 416 Hz, +-16 g
    {reg::CTRL2_G, 0x6C},                                // 416 Hz, +-2000 deg/s
    {0x06, kWatermark * kWords}, {0x07, 0}, {0x08, 0x09}, {0x09, 0},     // every reading of both, nothing else in the FIFO
    {reg::INT1_CTRL, 0x08},                              // watermark
    {reg::FIFO_CTRL5, reg::CONTINUOUS},
};

struct Trouble { uint32_t bus = 0, overruns = 0, misaligned = 0, uncounted = 0, stalls = 0, settings = 0; };

template <class Bus> class Fifo {
 public:
  Trouble trouble;
  SampleClock clock;
  explicit Fifo(Bus& bus) : bus_(bus) {}

  // The status of the app says "sensor error" as long as this is false.
  bool healthy() const { return running_ && failures_ < 5; }

  // Call at every watermark interrupt, and also at least every 100 ms: a sensor that has stopped raises no interrupt.
  template <class Send> void service(Core& core, Send&& send) {
    if (!running_ && !start()) return;
    uint8_t s[4];
    const bool read = bus_.read(reg::FIFO_STATUS1, s, 4);
    const int64_t now = bus_.micros();                   // after the status: what it counts was there by now
    if (!read) { fail(); return; }
    // At an overrun the counter may read 0 although the FIFO is full.
    if (s[1] & (reg::OVER_RUN | reg::FULL_SOON)) { trouble.overruns++; flush(); return; }
    if (s[2] | (s[3] & 3)) { trouble.misaligned++; flush(); return; }
    int n = (s[0] | (s[1] & 7) << 8) / kWords;           // a reading that is being written waits for the next time
    if (!n) {
      if (now - fed_ > 50000) { trouble.stalls++; running_ = false; }
      return;
    }
    fed_ = now;
    if (!clock.seen(count_ + n - 1, now)) { trouble.uncounted++; clock.forget(); flush(); return; }
    while (n > 0) {
      constexpr int kBurst = 8;
      uint8_t b[kBurst * kWords * 2];
      const int k = n < kBurst ? n : kBurst;
      if (!bus_.read(reg::FIFO_DATA_OUT_L, b, k * kWords * 2)) { fail(); flush(); return; }     // nobody knows how much was taken
      for (int i = 0; i < k; i++, count_++) {
        if (count_ < skip_ || !clock.ready()) continue;
        Raw r;
        for (int j = 0; j < 3; j++) { r.g[j] = word(b + (i * kWords + j) * 2); r.a[j] = word(b + (i * kWords + 3 + j) * 2); }
        core.add(r, clock.at(count_), clock.period(), hole_, send);
        hole_ = false;
      }
      n -= k;
    }
    failures_ = 0;
    if (now - checked_ > 1000000) { checked_ = now; look(core); }
  }

 private:
  static int16_t word(const uint8_t* b) { return int16_t(b[0] | b[1] << 8); }

  bool start() {
    uint8_t id = 0;
    hole_ = true;
    if (!bus_.read(reg::WHO_AM_I, &id, 1) || id != reg::ID || !bus_.write(reg::CTRL3_C, 1)) { fail(); return false; }
    bus_.wait(10);
    for (const Setting& s : kSettings) if (!bus_.write(s.reg, s.value)) { fail(); return false; }
    if (!settingsStand()) { fail(); return false; }
    clock.restart();
    count_ = 0;
    skip_ = 42;                                          // 0.1 s: the first values after switching on are not settled
    fed_ = checked_ = bus_.micros();
    return running_ = true;
  }

  // Empties the FIFO. What it held is lost, which is better than values on the wrong axis or at the wrong time.
  void flush() {
    hole_ = true;
    clock.restart();
    count_ = skip_ = 0;
    if (!bus_.write(reg::FIFO_CTRL5, 0) || !bus_.write(reg::FIFO_CTRL5, reg::CONTINUOUS)) running_ = false;
  }

  void fail() { trouble.bus++; if (++failures_ >= 5) running_ = false; }

  bool settingsStand() {
    for (const Setting& s : kSettings) {
      uint8_t v = 0;
      if (!bus_.read(s.reg, &v, 1) || v != s.value) return false;
    }
    return true;
  }

  // Once per second. A sensor that lost its supply for a moment comes back with another range.
  void look(Core& core) {
    if (!settingsStand()) { trouble.settings++; running_ = false; return; }
    uint8_t b[2];
    if (!bus_.read(reg::OUT_TEMP_L, b, 2)) return;
    const float t = word(b) / 256.f + 25;
    if (t >= -40 && t <= 100) core.temperature = t;
  }

  Bus& bus_;
  bool running_ = false, hole_ = true;
  int failures_ = 0;
  int64_t count_ = 0, skip_ = 0, fed_ = 0, checked_ = 0;
};

}  // namespace mos416
