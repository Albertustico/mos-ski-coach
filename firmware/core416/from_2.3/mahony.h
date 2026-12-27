// Mahony AHRS plus gyro bias model. Pure C++, no Arduino includes (host-testable).
// Units: gyro rad/s, accel m/s^2, temperature deg C. q rotates sensor -> world (z up).
#pragma once
#include <math.h>
#include "ROUND2_REFERENCE.hpp"
#include <stdint.h>
#include <string.h>

namespace mos {

constexpr float kG = 9.81f;
constexpr float kDeg = 0.01745329252f;

struct Vec3f {
  float x, y, z;
  Vec3f() : x(0), y(0), z(0) {}  // explicit constructors: the Arduino core builds with C++11
  Vec3f(float X, float Y, float Z) : x(X), y(Y), z(Z) {}
  float norm() const { return sqrtf(x * x + y * y + z * z); }
};
inline Vec3f operator+(Vec3f a, Vec3f b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3f operator-(Vec3f a, Vec3f b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3f operator*(Vec3f a, float s) { return {a.x * s, a.y * s, a.z * s}; }
inline Vec3f cross(Vec3f a, Vec3f b) {
  return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}

class Mahony {
 public:
  float kpNormal = 1.0f;
  float kpDynamic = 0.05f;
  float ki = 0.005f;
  float accelGate = 1.47f;  // 0.15 g
  // Start-up phase: Kp falls linearly from kpStart to kpNormal. With Kp = 1 alone a
  // 30 deg start error still is about 1.5 deg after 3 s, so the 3 s target needs this.
  float kpStart = 5.0f;
  float startSeconds = 1.5f;

  float q0 = 1, q1 = 0, q2 = 0, q3 = 0;

  Vec3f previousAccel;
  void reset() {
    q0 = 1;
    q1 = q2 = q3 = 0;
    eInt_ = Vec3f();
    t_ = 0;
  }
  void clearIntegral() { eInt_ = Vec3f(); }
  // Keeps the attitude and starts the fast alignment to gravity again.
  void resettle() { t_ = 0; }
  // The next acceleration has no neighbour to be compared with.
  void forgetAccel() { compare_ = false; }

  // w: bias-corrected gyro, a: specific force, dt in seconds.
  void update(Vec3f w, Vec3f a, float dt) {
    const float n = a.norm();
    Vec3f wc = w;
    if (n > 0.01f) {
      const bool calm = fabsf(n - kG) <= accelGate;
      const float jerk = compare_ && t_ > 0 && dt > 0 ? (a - previousAccel).norm() / (kG * dt) : 0;
      previousAccel = a;
      compare_ = true;
      const float confidence = mos_r2::unitWeight(fabsf(n / kG - 1), .05, .20) *
                               mos_r2::unitWeight(jerk, 1, 6);
      float kp = kpDynamic + (kpNormal - kpDynamic) * confidence;
      if (calm && t_ < startSeconds) kp = kpStart + (kpNormal - kpStart) * (t_ / startSeconds);
      const Vec3f v = {2 * (q1 * q3 - q0 * q2), 2 * (q0 * q1 + q2 * q3),
                       q0 * q0 - q1 * q1 - q2 * q2 + q3 * q3};
      const Vec3f e = cross(a * (1.0f / n), v);
      if (kp > 0.5f) eInt_ = eInt_ + e * (ki * dt);
      wc = wc + e * kp;
    }
    turn(wc + eInt_, dt);
    t_ += dt;
  }

  // Rotation only, without gravity.
  void turn(Vec3f wc, float dt) {
    const float h = 0.5f * dt;
    const float a0 = q0, b = q1, c = q2, d = q3;
    q0 += h * (-b * wc.x - c * wc.y - d * wc.z);
    q1 += h * (a0 * wc.x + c * wc.z - d * wc.y);
    q2 += h * (a0 * wc.y - b * wc.z + d * wc.x);
    q3 += h * (a0 * wc.z + b * wc.y - c * wc.x);
    const float inv = 1.0f / sqrtf(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3);
    q0 *= inv;
    q1 *= inv;
    q2 *= inv;
    q3 *= inv;
  }

  float roll() const {
    return atan2f(2 * (q0 * q1 + q2 * q3), q0 * q0 - q1 * q1 - q2 * q2 + q3 * q3);
  }
  float norm() const { return sqrtf(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3); }

 private:
  Vec3f eInt_;
  float t_ = 0;
  bool compare_ = true;
};

// b_g(T) = b0 + k (T - T0), fitted from up to 16 (T, b) points. Plain data: saved to flash as is.
struct BiasModel {
  static constexpr int kMax = 16;
  static constexpr float kMaxBias = 20 * kDeg;  // the still detector accepts nothing larger
  uint32_t magic = 0x4D4F5342;  // "MOSB"
  int32_t count = 0;
  int32_t next = 0;
  float T[kMax] = {};
  Vec3f b[kMax] = {};
  float T0 = 0;
  Vec3f b0, k;

  // The flash memory checks its own entries, so only the meaning is checked here. Layout and key are those of firmware 2.2.
  bool valid() const {
    if (magic != 0x4D4F5342 || count < 0 || count > kMax || next < 0 || next >= kMax) return false;
    if (count < kMax && next != count) return false;
    for (int i = 0; i < count; i++)
      if (!(T[i] >= -40 && T[i] <= 100) || !(b[i].norm() <= kMaxBias)) return false;
    if (!(T0 >= -40 && T0 <= 100) || !(b0.norm() <= kMaxBias)) return false;
    return !(k.norm() > kMaxBias) && k.norm() == k.norm() && (count > 0 || b0.norm() == 0);
  }
  Vec3f at(float temp) const { return b0 + k * (temp - T0); }

  void add(float temp, Vec3f bias) {
    int slot = -1;
    for (int i = 0; i < count; i++)
      if (fabsf(T[i] - temp) < 0.5f) slot = i;  // refresh a point at the same temperature
    if (slot < 0) {
      slot = next;
      next = (next + 1) % kMax;
      if (count < kMax) count++;
    }
    T[slot] = temp;
    b[slot] = bias;
    fit(temp, bias);
  }

 private:
  void fit(float temp, Vec3f latest) {
    float lo = T[0], hi = T[0], mt = 0;
    Vec3f mb;
    for (int i = 0; i < count; i++) {
      lo = fminf(lo, T[i]);
      hi = fmaxf(hi, T[i]);
      mt += T[i] / count;
      mb = mb + b[i] * (1.0f / count);
    }
    if (count < 3 || hi - lo < 10.0f) {
      T0 = temp;
      b0 = latest;
      k = Vec3f();
      return;
    }
    float stt = 0;
    Vec3f stb;
    for (int i = 0; i < count; i++) {
      const float d = T[i] - mt;
      stt += d * d;
      stb = stb + (b[i] - mb) * d;
    }
    T0 = mt;
    b0 = mb;
    k = stb * (1.0f / stt);
  }
};

// Finds still windows and feeds the bias model.
class StillDetector {
 public:
  bool relaxed = false;  // lift mode (command 0x08): the app allows learning with some movement, while the rider stands or sits
  bool force = false;    // command 0x04: accept any constant rate as bias

  // Returns true when a window completed and the model was updated.
  bool update(Vec3f wRaw, Vec3f a, float temp, float dt, BiasModel& m) {
    const bool rel = relaxed && !force;
    const float wLim = (rel ? 10.0f : 3.0f) * kDeg;
    const float aLim = (rel ? 0.10f : 0.03f) * kG;
    const float need = rel ? 3.0f : 1.5f;
    // Without a known bias the offset itself may exceed 3 deg/s. Then the rate is
    // compared with the running mean of the window instead.
    const bool unknown = force || m.count == 0;
    const Vec3f ref = unknown ? (n_ > 0 ? sum_ * (1.0f / n_) : wRaw) : m.at(temp);
    still_ = (wRaw - ref).norm() < wLim && fabsf(a.norm() - kG) < aLim &&
             (!unknown || wRaw.norm() < 20.0f * kDeg);
    if (!still_) {
      clear();
      return false;
    }
    sum_ = sum_ + wRaw;
    n_++;
    t_ += dt;
    if (t_ < need) return false;
    Vec3f mean = sum_ * (1.0f / n_);
    if (rel && m.count > 0) {  // a chair that turns slowly looks the same as an offset, so only a quarter counts
      const Vec3f cur = m.at(temp);
      mean = cur + (mean - cur) * 0.25f;
    }
    m.add(temp, mean);
    force = false;
    clear();
    return true;
  }
  bool still() const { return still_; }
  // Readings are missing, or a new command: the window begins again.
  void reset() { clear(); still_ = false; }

 private:
  void clear() {
    sum_ = Vec3f();
    n_ = 0;
    t_ = 0;
  }
  Vec3f sum_;
  int n_ = 0;
  float t_ = 0;
  bool still_ = false;
};

}  // namespace mos
