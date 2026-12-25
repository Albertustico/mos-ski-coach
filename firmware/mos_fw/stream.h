// Time base of the readings and the four readings behind every transmitted value. No Arduino, tested on the host.
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include "mahony.h"

namespace mos {

constexpr int32_t kTickUs = 2500;        // planned distance of two readings while connected
constexpr int32_t kIdleTickUs = 40000;   // while nobody is connected
constexpr int32_t kHoleUs = 7600;        // more than two readings missing: no packet may reach across
constexpr int32_t kKeepUs = 20000;       // beyond this the values before the hole are worth an incomplete packet
constexpr int32_t kFusionUs = 10000;     // longest single step of the attitude filter
constexpr int32_t kBridgeUs = 100000;    // beyond this the turn in between is unknown

struct Reading {
  Vec3f a, w;                            // m/s^2, rad/s, not corrected
  float q[4] = {1, 0, 0, 0};
  bool railed = false;                   // a channel at the end of its range
};

// The app numbers the four samples of a packet on at 1/104 s or 0.1 s. So they are taken from the reading times on
// exactly this grid, and not by counting readings: a missed reading moves nothing that follows.
class SampleGrid {
 public:
  void restart() { count_ = 0; running_ = false; }

  // One reading, `t` in us. Returns true if a sample is due: `out` and `stamp` are set.
  bool add(int64_t t, const Reading& r, bool slow, Reading& out, int64_t& stamp) {
    ring_[head_] = r;
    time_[head_] = t;
    head_ = (head_ + 1) % kDepth;
    if (count_ < kDepth) count_++;
    fresh_++;
    if (!running_ || slow != slow_) {
      running_ = true;
      slow_ = slow;
      next_ = t + kDelayUs;
      rest_ = 0;
      count_ = fresh_ = 1;
      return false;
    }
    // the middle of the last four readings is 3.75 ms old
    if (t - kDelayUs < next_ - kTickUs / 2) return false;
    out = average();
    stamp = skip();
    fresh_ = 0;
    return true;
  }

  // Readings stopped. A sample that only waited for its later readings is the nearest single one of them.
  bool pending(Reading& out, int64_t& stamp) {
    if (!running_ || slow_ || !count_ || next_ > time(0) + kTickUs / 2) return false;
    int best = 0;
    for (int i = 1; i < count_; i++) if (llabs(time(i) - next_) < llabs(time(best) - next_)) best = i;
    out = at(best);
    stamp = skip();
    return true;
  }
  // The place of a sample that was not measured.
  int64_t skip() {
    const int64_t s = next_;
    step();
    return s;
  }
  // Readings are back since `t`. The next packet must not begin before the last one has ended.
  void resume(int64_t t) {
    // the mean of the first two readings lies near `t`, that of the first three one tick later
    if (next_ < t + kTickUs) { next_ = next_ <= t ? t : t + kTickUs; rest_ = 0; }
    count_ = fresh_ = 0;
  }

 private:
  void step() {
    if (slow_) {
      next_ += 100000;
    } else {
      next_ += 9615;                     // 1/104 s = 9615 + 5/13 us
      rest_ += 5;
      if (rest_ >= 13) { rest_ -= 13; next_++; }
    }
  }
  static constexpr int kDepth = 4;
  static constexpr int32_t kDelayUs = 3 * kTickUs / 2;

  // Vibration above 52 Hz would show up as a slow movement if single readings were sent. The mean of four
  // removes most of it. A reading at the end of the range is passed on as it is, so that the app sees it.
  Reading average() const {
    Reading m;
    m.q[0] = 0;
    const Reading& last = at(0);
    for (int i = 0; i < count_; i++) {
      const Reading& r = at(i);
      m.a = m.a + r.a;
      m.w = m.w + r.w;
      const float s = r.q[0] * last.q[0] + r.q[1] * last.q[1] + r.q[2] * last.q[2] + r.q[3] * last.q[3] < 0 ? -1 : 1;
      for (int k = 0; k < 4; k++) m.q[k] += s * r.q[k];
    }
    m.a = m.a * (1.0f / count_);
    m.w = m.w * (1.0f / count_);
    const float n = 1 / sqrtf(m.q[0] * m.q[0] + m.q[1] * m.q[1] + m.q[2] * m.q[2] + m.q[3] * m.q[3]);
    for (int k = 0; k < 4; k++) m.q[k] *= n;
    for (int i = 0; i < count_ && i < fresh_; i++) {
      if (at(i).railed) { m.a = at(i).a; m.w = at(i).w; m.railed = true; break; }
    }
    return m;
  }
  const Reading& at(int back) const { return ring_[(head_ + 2 * kDepth - 1 - back) % kDepth]; }

  int64_t time(int back) const { return time_[(head_ + 2 * kDepth - 1 - back) % kDepth]; }

  Reading ring_[kDepth];
  int64_t time_[kDepth] = {};
  int head_ = 0, count_ = 0, fresh_ = 0, rest_ = 0;
  int64_t next_ = 0;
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
