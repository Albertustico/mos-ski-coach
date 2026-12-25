// Time base of the readings and the choice of those that are transmitted. No Arduino, tested on the host.
#pragma once
#include <stdint.h>
#include "mahony.h"

namespace mos {

constexpr int32_t kTickUs = 2500;        // planned distance of two readings while connected
constexpr int32_t kIdleTickUs = 40000;   // while nobody is connected
constexpr int32_t kHoleUs = 7600;        // more than two readings missing: nothing is learned across
constexpr int32_t kFusionUs = 10000;     // longest single step of the attitude filter
constexpr int32_t kBridgeUs = 100000;    // beyond this the turn in between is unknown, and a packet that had begun is dropped

struct Reading {
  Vec3f a, w;                            // m/s^2, rad/s, not corrected
  float q[4] = {1, 0, 0, 0};
};

// The app numbers the four samples of a packet on at 1/104 s or 0.1 s. So the reading nearest to each place of exactly this
// grid is sent, and not every fourth one: a missed reading moves nothing that follows.
class SampleGrid {
 public:
  void restart() { running_ = false; }

  // One reading, `t` in us. Returns true if a sample is due: `out` and `stamp` are set.
  bool add(int64_t t, const Reading& r, bool slow, Reading& out, int64_t& stamp) {
    if (!running_ || slow != slow_) {
      running_ = true;
      slow_ = slow;
      next_ = before_ = t;
      rest_ = 0;
    }
    const bool due = t >= next_ - kTickUs / 2;
    if (due) {
      const bool earlier = next_ - before_ < t - next_;
      out = earlier ? last_ : r;
      sent_ = earlier ? before_ : t;
      stamp = step();
    }
    before_ = t;
    last_ = r;
    return due;
  }

  // Readings are missing until `t`. The last one before the hole is due if it was not sent yet and is the nearest.
  bool unsent(int64_t t, Reading& out, int64_t& stamp) {
    if (!running_ || slow_ || before_ <= sent_ || next_ - before_ >= t - next_) return false;
    out = last_;
    sent_ = before_;
    stamp = step();
    return true;
  }
  // Readings are back since `t`. A packet that had begun goes on with them, as in firmware 2.2. The times of these up to three
  // samples are too early then, but the app sees the jump at the next packet and does not rate what is next to it. Dropping
  // the packet instead made the hole longer, and the app lost more runs.
  void resume(int64_t t) {
    before_ = t;
    if (next_ < t) { next_ = t; rest_ = 0; }
  }

 private:
  int64_t step() {
    const int64_t s = next_;
    if (slow_) {
      next_ += 100000;
    } else {
      next_ += 9615;                     // 1/104 s = 9615 + 5/13 us
      rest_ += 5;
      if (rest_ >= 13) { rest_ -= 13; next_++; }
    }
    return s;
  }

  Reading last_;
  int64_t next_ = 0, before_ = 0, sent_ = 0;
  int32_t rest_ = 0;
  bool running_ = false, slow_ = false;
};

// Feeds the attitude filter with the time that really went by.
class Attitude {
 public:
  Mahony filter;
  void restart() { filter.resettle(); known_ = false; }

  void add(int64_t t, Vec3f w, Vec3f a) {
    const int64_t gap = known_ ? t - last_ : kTickUs;
    if (gap > kBridgeUs) {
      filter.resettle();                 // the tilt is found again within 1.5 calm seconds, as after the start
      filter.update(w, a, kTickUs * 1e-6f);
    } else if (gap > kFusionUs) {
      // readings are missing: the rate is taken as a straight line between its neighbours
      const int n = (gap + kTickUs - 1) / kTickUs;
      const float dt = gap * 1e-6f / n;
      for (int i = 0; i < n; i++) filter.turn(w_ + (w - w_) * ((i + 0.5f) / n), dt);
      filter.forgetAccel();
    } else if (gap > 0) {
      filter.update(w, a, gap * 1e-6f);
    }
    last_ = t;
    w_ = w;
    known_ = true;
  }

 private:
  int64_t last_ = 0;
  Vec3f w_;
  bool known_ = false;
};

}  // namespace mos
