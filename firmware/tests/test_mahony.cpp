// g++ -std=c++17 -O2 -Wall -Wextra -I../mos_fw test_mahony.cpp -o test_mahony
#include <cstdio>
#include <initializer_list>

#include "mahony.h"
using namespace mos;

static int failures = 0;
static void check(bool ok, const char* name, float value) {
  printf("%s  %-52s %.4f\n", ok ? "OK  " : "FAIL", name, value);
  if (!ok) failures++;
}
static const float DT = 1.0f / 208;
static Vec3f gravity(float roll) { return {0, kG * sinf(roll), kG * cosf(roll)}; }

int main() {
  {  // (a) 30 deg roll from identity
    Mahony m;
    for (int i = 0; i < 3 * 208; i++) m.update({0, 0, 0}, gravity(30 * kDeg), DT);
    check(fabsf(m.roll() / kDeg - 30) < 1, "(a) roll after 3 s [deg]", m.roll() / kDeg);
    Mahony p;  // reference without the start-up phase, informative only
    p.startSeconds = 0;
    for (int i = 0; i < 3 * 208; i++) p.update({0, 0, 0}, gravity(30 * kDeg), DT);
    printf("      without start-up phase: %.2f deg\n", p.roll() / kDeg);
  }
  {  // (b) 1 rad/s about X with consistent gravity, (c) normalised
    Mahony m;
    float worst = 0;
    for (int i = 1; i <= 208; i++) {
      m.update({1, 0, 0}, gravity(i * DT), DT);
      worst = fmaxf(worst, fabsf(m.norm() - 1));
    }
    check(fabsf(m.roll() / kDeg - 57.3f) < 0.5f, "(b) roll after 1 s at 1 rad/s [deg]", m.roll() / kDeg);
    check(worst < 1e-5f, "(c) max |norm - 1|", worst);
  }
  {  // centripetal load is gated: 1.8 g sideways must barely move the attitude
    Mahony m;
    for (int i = 0; i < 3 * 208; i++) m.update({0, 0, 0}, {0, 0, kG}, DT);
    for (int i = 0; i < 208; i++) m.update({0, 0, 0}, {0, 1.5f * kG, kG}, DT);
    check(fabsf(m.roll() / kDeg) < 3.5f, "dynamic gating, roll error after 1 s [deg]", m.roll() / kDeg);
  }
  {  // bias over temperature: 3 points, 20 K spread
    BiasModel b;
    for (float T : {20.f, 10.f, 0.f}) b.add(T, {0.01f + 0.001f * (T - 20), 0, 0});
    check(fabsf(b.at(-10).x - (-0.02f)) < 1e-5f, "bias extrapolated to -10 C [rad/s]", b.at(-10).x);
    BiasModel c;
    c.add(20, {0.01f, 0, 0});
    c.add(15, {0.02f, 0, 0});
    check(fabsf(c.at(0).x - 0.02f) < 1e-6f, "too few points: latest bias, no slope", c.at(0).x);
  }
  {  // still detection finds a 5 deg/s offset, relaxed mode learns nothing
    BiasModel b;
    StillDetector s;
    int n = 0;
    for (int i = 0; i < 2 * 208; i++) n += s.update({5 * kDeg, 0, 0}, {0, 0, kG}, 20, DT, b);
    check(n == 1 && fabsf(b.at(20).x / kDeg - 5) < 0.01f, "first bias found [deg/s]", b.at(20).x / kDeg);
    s = StillDetector();
    s.relaxed = true;
    n = 0;
    for (int i = 0; i < (int)(3.2f * 208); i++) n += s.update({9 * kDeg, 0, 0}, {0, 0, 1.05f * kG}, 20, DT, b);
    check(n == 0 && s.still() && fabsf(b.at(20).x / kDeg - 5) < 0.01f, "lift mode: still, but no offset learned [deg/s]", b.at(20).x / kDeg);
    s = StillDetector();
    n = 0;
    for (int i = 0; i < 4 * 208; i++) n += s.update({20 * kDeg, 0, 0}, {0, 0, kG}, 20, DT, b);
    check(n == 0, "motion is not taken as bias", (float)n);
  }
  printf(failures ? "FAILED: %d\n" : "ALL OK\n", failures);
  return failures ? 1 : 0;
}
