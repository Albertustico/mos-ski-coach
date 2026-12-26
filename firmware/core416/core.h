// From readings at 416 Hz to the packets of firmware 2.x: attitude, offset, vibration, choice of the 104 values per second, commands.
// No board, no Arduino, tested on a computer. The packet, the commands and the limits are those of firmware 2.3 (see README.md).
#pragma once
#include <math.h>
#include <stdint.h>
#include <string.h>
#include "from_2.3/gatt.h"
#include "from_2.3/mahony.h"

namespace mos416 {

using mos::Vec3f;
using mos::kDeg;
using mos::kG;

constexpr float kAccLsb = .000488f * kG;       // m/s^2 at +-16 g. Both ranges are native to the ST sensors, so raw values are
constexpr float kGyroLsb = .07f * kDeg;        // rad/s at +-2000 deg/s    handed on as they are
constexpr int64_t kBridgeUs = 100000;          // beyond this the turn in between is unknown

struct Raw { int16_t g[3], a[3]; };            // the order in the FIFO

// Vibration of the last 0.25 s. Firmware 2.x: 100 readings at 400 Hz that follow the mean with 0.25 per reading.
class Vibration {
 public:
  static constexpr int kWindow = 104;
  bool known = false;                          // a complete window without a hole
  uint16_t word = 0;
  void restart() { energy_ = 0; samples_ = crossings_ = sign_ = 0; known = false; }
  void add(float g) {
    baseline_ += .2416554f * (g - baseline_);  // 1 - .75^(400/416)
    const float ac = g - baseline_;
    energy_ += ac * ac;
    const int side = ac > .008f ? 1 : ac < -.008f ? -1 : 0;
    if (side && side == -sign_) ++crossings_;
    if (side) sign_ = side;
    if (++samples_ < kWindow) return;
    const int rms = lroundf(250 * sqrtf(energy_ / samples_));
    word = uint16_t((rms > 255 ? 255 : rms) | ((crossings_ > 63 ? 255 : crossings_ * 4) << 8));
    known = true;
    energy_ = 0;
    samples_ = crossings_ = 0;
  }

 private:
  float baseline_ = 1, energy_ = 0;
  int samples_ = 0, crossings_ = 0, sign_ = 0;
};

// The app numbers the four values of a packet on at 1/104 s. So the reading nearest to each place of exactly this grid on the crystal
// clock is sent. Every fourth reading would be 104 per second only for a sensor whose oscillator is right.
class Grid {
 public:
  struct Value { Raw raw; float q[4]; bool still, learned; };
  void restart() { running_ = false; }

  bool add(int64_t t, double period, const Value& v, bool slow, Value& out, int64_t& stamp) {
    if (!running_ || slow != slow_) { running_ = true; slow_ = slow; next_ = before_ = t; rest_ = 0; }
    const bool due = t >= next_ - int64_t(period / 2);
    if (due) {
      const bool earlier = next_ - before_ < t - next_;
      out = earlier ? last_ : v;
      sent_ = earlier ? before_ : t;
      stamp = step();
    }
    before_ = t;
    last_ = v;
    return due;
  }
  // Readings are missing until `t`. The last one before the hole is due if it was not sent yet and is the nearest.
  bool unsent(int64_t t, Value& out, int64_t& stamp) {
    if (!running_ || slow_ || before_ <= sent_ || next_ - before_ >= t - next_) return false;
    out = last_;
    sent_ = before_;
    stamp = step();
    return true;
  }
  void resume(int64_t t) {
    before_ = t;
    if (next_ < t) { next_ = t; rest_ = 0; }
  }

 private:
  int64_t step() {
    const int64_t s = next_;
    if (slow_) { next_ += 100000; return s; }
    next_ += 9615;                             // 1/104 s = 9615 + 5/13 us
    rest_ += 5;
    if (rest_ >= 13) { rest_ -= 13; next_++; }
    return s;
  }
  Value last_ = {};
  int64_t next_ = 0, before_ = 0, sent_ = 0;
  int rest_ = 0;
  bool running_ = false, slow_ = false;
};

enum class Ask : uint8_t { nothing, blink, sleep };      // what the board has to do about a command

class Core {
 public:
  mos::Mahony attitude;
  mos::BiasModel bias;                         // the board loads it from its flash memory and stores it when `biasChanged`
  bool biasChanged = false, streaming = false;
  bool calm = false;                           // hardly any movement for 12 s: 10 values per second
  float temperature = 25;                      // of the motion sensor

  // Only for the time of the packets. Nothing else depends on the clock of the phone.
  Ask command(const uint8_t* b, int n, uint32_t arrivedMs) {
    if (n < 1) return Ask::nothing;
    switch (b[0]) {
      case CMD_START: streaming = true; packet_.n = 0; grid_.restart(); break;
      case CMD_STOP: streaming = false; packet_.n = 0; quiet_ = 0; calm = false; break;
      case CMD_TIME_SYNC:
        if (n == 5) offsetMs_ = (uint32_t(b[1]) | uint32_t(b[2]) << 8 | uint32_t(b[3]) << 16 | uint32_t(b[4]) << 24) - arrivedMs;
        break;
      case CMD_BIAS_CAL: detector_.reset(); detector_.force = true; break;
      case CMD_LIFT_MODE: if (n == 2) detector_.relaxed = b[1]; break;
      case CMD_BLINK: return Ask::blink;
      case CMD_SLEEP: return streaming ? Ask::nothing : Ask::sleep;
      default: break;                          // also 0x10: the packet cannot tell another rate, so it is never changed
    }
    return Ask::nothing;
  }
  void disconnected() { streaming = false; detector_.relaxed = false; interrupt(); }
  uint8_t state() const { return detector_.force ? ST_BIAS_CAL : streaming ? ST_STREAMING : ST_IDLE; }

  // One reading. `t` us on the crystal clock, `period` us as measured, `hole`: readings are missing before this one.
  template <class Send> void add(const Raw& raw, int64_t t, double period, bool hole, Send&& send) {
    const Vec3f a(raw.a[0] * kAccLsb, raw.a[1] * kAccLsb, raw.a[2] * kAccLsb);
    const Vec3f w(raw.g[0] * kGyroLsb, raw.g[1] * kGyroLsb, raw.g[2] * kGyroLsb);
    const int64_t gap = t - last_;
    const float dt = float(period * 1e-6);
    const bool lost = started_ && hole;
    if (lost && (gap > kBridgeUs || gap <= 0)) {
      interrupt();
      attitude.resettle();                     // the tilt is found again within 1.5 calm seconds, as after the start
    } else if (lost) {
      Grid::Value v;
      int64_t stamp;
      if (packet_.n && grid_.unsent(t, v, stamp)) emit(stamp, v, send);
      grid_.resume(t);
      vibration_.restart();
      detector_.reset();
    }
    if (detector_.update(w, a, temperature, dt, bias)) biasChanged = true;
    const Vec3f turn = w - bias.at(temperature);
    if (lost && gap > 0 && gap <= kBridgeUs) {
      // the rate is taken as a straight line between its neighbours
      const int n = int(gap / period + .5) > 0 ? int(gap / period + .5) : 1;
      for (int i = 0; i < n; i++) attitude.turn(before_ + (turn - before_) * ((i + .5f) / n), gap * 1e-6f / n);
      attitude.forgetAccel();
    } else {
      attitude.update(turn, a, dt);
    }
    before_ = turn;
    last_ = t;
    started_ = true;
    const float g = a.norm() / kG;
    vibration_.add(g);

    // rest as in firmware 2.3
    quiet_ = fabsf(g - 1) >= .15f || turn.norm() >= 20 * kDeg ? 0 : quiet_ + period;
    if ((quiet_ > 12e6) != calm) { calm = !calm; packet_.n = 0; grid_.restart(); }
    if (!streaming) return;
    Grid::Value v = {raw, {attitude.q0, attitude.q1, attitude.q2, attitude.q3}, detector_.still(), bias.count > 0}, out;
    int64_t stamp;
    if (grid_.add(t, period, v, calm, out, stamp)) emit(stamp, out, send);
  }

 private:
  // Nothing may reach across: the next packet starts later, and the app sees that in its time.
  void interrupt() { packet_.n = 0; grid_.restart(); vibration_.restart(); detector_.reset(); }

  static int16_t q14(float v) { return int16_t(lroundf(v * 16384)); }

  template <class Send> void emit(int64_t stamp, const Grid::Value& v, Send&& send) {
    if (!packet_.n) {
      packet_.t_ms = uint32_t((stamp + 500) / 1000) + offsetMs_;
      packet_.flags = (calm ? FL_LIFT : 0) | FL_STILL;
    }
    if (!v.still) packet_.flags &= ~FL_STILL;
    if (v.learned) packet_.flags |= FL_CALIB_OK;
    const Vec3f a(v.raw.a[0] * kAccLsb, v.raw.a[1] * kAccLsb, v.raw.a[2] * kAccLsb);
    if (a.norm() < .3f * kG) packet_.flags |= FL_FREEFALL;
    ImuSample& s = packet_.s[packet_.n++];
    for (int i = 0; i < 4; i++) s.q[i] = q14(v.q[i]);
    memcpy(s.a, v.raw.a, sizeof s.a);
    memcpy(s.g, v.raw.g, sizeof s.g);
    if (packet_.n < 4) return;
    // Without a complete window there is no word. The app reads such a packet too and then does not judge the snow.
    if (vibration_.known) embed(packet_, vibration_.word);
    send(packet_);
    packet_.n = 0;
    ++packet_.seq;
  }

  mos::StillDetector detector_;
  Vibration vibration_;
  Grid grid_;
  ImuPacket packet_ = {};
  Vec3f before_;
  int64_t last_ = 0;
  double quiet_ = 0;
  uint32_t offsetMs_ = 0;
  bool started_ = false;
};

}  // namespace mos416
