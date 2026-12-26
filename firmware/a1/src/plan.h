// When does the sensor measure, rest or sleep, and when is the battery empty? No board, tested on a computer.
#pragma once
#include <stdint.h>

namespace a1 {

enum class Mode : uint8_t {
  live,                                                  // measures at 416 Hz, can be found quickly
  rest,                                                  // nobody is connected: the motion sensor only watches, seldom to be found
  sleep,                                                 // radio off until the boot is moved
  empty,                                                 // everything off until the battery was charged
};

// The A1.2 refuses to charge a cell below 2.9 to 3.31 V, so this sensor must have stopped before that, whatever its converter says. It may
// be wrong by about 4 % (assumed: 3 % reference and gain of the nRF52832, 1.2 % the two resistors), that is 0.14 V: at 3.5 V displayed the
// cell has at least 3.36 V. 4.1 V is where the charger stops. The percentage is a straight line and no more than an estimate.
constexpr int kEmptyMv = 3500, kFullMv = 4100, kChargedMv = 3650;
constexpr int percent(int mv) { return mv <= kEmptyMv ? 0 : mv >= kFullMv ? 100 : (mv - kEmptyMv) * 100 / (kFullMv - kEmptyMv); }

// The middle one of the last five measurements. A value that no lithium cell has counts as failed.
class Cell {
 public:
  void add(int mv) { mv_[next_] = mv >= 2500 && mv <= 4500 ? mv : 0; next_ = (next_ + 1) % 5; }
  int value() const {
    int v[5], n = 0;
    for (int m : mv_) {
      if (!m) continue;
      int i = n++;
      for (; i > 0 && v[i - 1] > m; --i) v[i] = v[i - 1];
      v[i] = m;
    }
    return n ? v[n / 2] : 0;
  }

 private:
  int mv_[5] = {}, next_ = 0;
};

class Plan {
 public:
  static constexpr uint32_t kAloneMs = 30000, kStillMs = 180000;
  static constexpr int kConfirm = 5;                     // seconds: the voltage drops for a moment under load
  Mode mode = Mode::live;

  explicit Plan(uint32_t now = 0) : alone_(now), moving_(now) {}
  void moved(uint32_t now) { moving_ = now; if (mode == Mode::sleep) wake(now); }
  void disconnected(uint32_t now) { alone_ = now; }
  void stopped(uint32_t now) { moving_ = now; }          // a recording ended: the three minutes begin again
  // The motion sensor cannot watch, so nothing would ever wake this one. It stays to be found and reports the error.
  void cannotSleep(uint32_t now) { if (mode == Mode::sleep) wake(now); }
  void sleepNow() { if (mode != Mode::empty) mode = Mode::sleep; }
  // Once per second, asleep every 5 s. 0: could not be measured, that is neither empty nor charged. But a sensor that does not know its
  // battery for long must not go on until it is flat.
  static constexpr int kBlind = 600;
  void battery(uint32_t now, int mv) {
    blind_ = mv ? 0 : blind_ + 1;
    low_ = mv && mv < kEmptyMv ? low_ + 1 : 0;
    high_ = mv >= kChargedMv ? high_ + 1 : 0;
    if (low_ >= kConfirm || blind_ >= kBlind) mode = Mode::empty;
    if (mode == Mode::empty && high_ >= kConfirm) wake(now);
  }
  Mode update(uint32_t now, bool connected, bool streaming) {
    if (mode == Mode::empty || mode == Mode::sleep) return mode;
    // Never while recording: a chairlift can be calm for longer than three minutes.
    if (now - moving_ > kStillMs && !(connected && streaming)) return mode = Mode::sleep;
    return mode = connected || now - alone_ < kAloneMs ? Mode::live : Mode::rest;
  }

 private:
  void wake(uint32_t now) { mode = Mode::live; alone_ = moving_ = now; }
  uint32_t alone_, moving_;
  int low_ = 0, high_ = 0, blind_ = 0;
};

}  // namespace a1
