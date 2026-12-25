// A sensor other than the M5 on a computer: the fusion of the firmware at any rate. The headers are used unchanged, only the vibration
// word is scaled to the rate. argv: rate in Hz. stdin: doubles, 8 per reading (time, accel x y z in m/s^2, gyro x y z in rad/s,
// 2 = the app allows generous learning). stdout: doubles, 7 per reading (quaternion, still, offset known, vibration word).
#include <cstdio>
#include <cstdlib>
#include "mahony.h"
using namespace mos;

int main(int, char** v) {
  const double hz = atof(v[1]);
  const float dt = 1 / hz, follow = 1 - pow(.75, 400 / hz);   // 0.25 per reading at 400 Hz
  const int window = lround(hz / 4);
  Mahony fusion;
  StillDetector detector;
  BiasModel bias;
  float baseline = 1, energy = 0;
  int samples = 0, crossings = 0, sign = 0, word = 0;
  double row[8];
  while (fread(row, sizeof row, 1, stdin) == 1) {
    Vec3f a(row[1], row[2], row[3]), raw(row[4], row[5], row[6]);
    detector.relaxed = (int)row[7] & 2;
    detector.update(raw, a, 20, dt, bias);
    fusion.update(raw - bias.at(20), a, dt);
    const float g = a.norm() / kG;
    baseline += follow * (g - baseline);
    const float ac = g - baseline;
    energy += ac * ac;
    const int side = ac > .008f ? 1 : ac < -.008f ? -1 : 0;
    if (side && side == -sign) ++crossings;
    if (side) sign = side;
    if (++samples == window) {
      const int rms = lroundf(250 * sqrtf(energy / samples));
      word = (rms > 255 ? 255 : rms) | ((crossings > 63 ? 255 : crossings * 4) << 8);
      energy = 0;
      samples = crossings = 0;
    }
    double out[7] = {fusion.q0, fusion.q1, fusion.q2, fusion.q3, (double)detector.still(), (double)(bias.count > 0), (double)word};
    fwrite(out, sizeof out, 1, stdout);
  }
}
