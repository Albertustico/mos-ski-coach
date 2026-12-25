// Watches over the motion sensor, the battery measurement and the load of the processor. No Arduino, tested on the host.
#pragma once
#include <stdint.h>
#include <string.h>

// The motion sensor stopped answering, or answers with the same 14 bytes again and again. Its noise is several steps in
// acceleration, so a running one never repeats all channels for a tenth of a second.
struct ImuWatch {
  static constexpr int kFailed = 20, kFrozen = 40, kFine = 20;
  uint8_t last[14] = {};
  int failed = 0, same = 0, changing = 0;
  uint32_t failures = 0, resets = 0;
  void restart() { failed = same = changing = 0; memset(last, 0, sizeof last); }
  void miss() { ++failed; ++failures; }
  void got(const uint8_t* b) {
    failed = 0;
    same = memcmp(b, last, sizeof last) ? 0 : same + 1;
    if (!same) ++changing;
    memcpy(last, b, sizeof last);
  }
  bool frozen() const { return same >= kFrozen; }
  // Only after it has delivered new values for a while. An error must not end with the first repeated one.
  bool fine() const { return !broken() && changing >= kFine; }
  bool broken() const { return failed >= kFailed || frozen(); }
};

// One measurement per second, the median of the last eight. A failed one arrives as 0 mV and must not lower the result.
// Without a valid one in the window 0 is reported, which the app shows as unknown and not as empty.
struct BatteryFilter {
  static constexpr int kSize = 8;
  int mv[kSize] = {};
  int next = 0;
  void add(int cell) {
    mv[next] = cell >= 2500 && cell <= 4500 ? cell : 0;
    next = (next + 1) % kSize;
  }
  int value() const {
    int v[kSize], n = 0;
    for (int m : mv) {
      if (!m) continue;
      int i = n++;
      for (; i > 0 && v[i - 1] > m; --i) v[i] = v[i - 1];
      v[i] = m;
    }
    return n ? (v[(n - 1) / 2] + v[n / 2]) / 2 : 0;
  }
};

// The processor starts at 80 MHz. If readings are missed again and again while recording, it has to run faster.
// Single long pauses do not count: they come from the radio or the flash memory and not from the load.
struct LoadWatch {
  static constexpr int kEvents = 5;
  static constexpr uint32_t kWindowMs = 10000;
  uint32_t from = 0;
  int events = 0;
  bool add(uint32_t now, bool missed) {
    if (now - from >= kWindowMs) { from = now; events = 0; }
    return missed && ++events == kEvents;
  }
};

// The display controller keeps working behind a dark backlight. Between sleep and wake the data sheet asks for 120 ms.
struct PanelRest {
  static constexpr uint32_t kDarkMs = 30000, kSettleMs = 120;
  enum Step { stay, sleep, wake };
  bool asleep = false;
  uint32_t changed = 0, lit = 0;
  Step update(uint32_t now, bool wanted) {
    if (wanted) lit = now;
    if (now - changed < kSettleMs) return stay;
    if (asleep && wanted) { asleep = false; changed = now; return wake; }
    if (!asleep && !wanted && now - lit >= kDarkMs) { asleep = true; changed = now; return sleep; }
    return stay;
  }
  bool ready(uint32_t now) const { return !asleep && now - changed >= kSettleMs; }
};
