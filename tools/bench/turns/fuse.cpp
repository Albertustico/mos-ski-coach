// The sampling loop of firmware/mos_fw/mos_fw.ino on a computer: offset learning, fusion, vibration word, rest rate, packets.
// The headers of the firmware are used unchanged. stdin: doubles, 8 per 2.5 ms step (sensor clock in s, accel x y z in m/s^2,
// gyro x y z in rad/s, 1 = received + 2 = the app has sent "lift mode" + 4 = the sensor did not take this reading). stdout: one double (index of the last step) + 88 byte packet.
#include <cstdio>
#include "mahony.h"
#include "gatt.h"
#include "power.h"
using namespace mos;

static int16_t quantize(float v) { return (int16_t)lroundf(fmaxf(-32768, fminf(32767, v))); }

int main() {
  Mahony fusion;
  Vibration vibration;
  StillDetector detector;
  BiasModel bias;
  Power power;
  ImuPacket packet{};
  double row[8];
  bool lost = false;
  int phase = 0, mode = 0;
  for (long i = 0; fread(row, sizeof row, 1, stdin) == 1; i++) {
    if (i && (int)row[7] & 4) continue;  // the loop was late or the chip did not answer: the clock goes on, the fusion does not
    const uint32_t now = (uint32_t)(int64_t)floor(row[0] * 1000);
    if (!i) power.reset(now);
    Vec3f a(row[1], row[2], row[3]), raw(row[4], row[5], row[6]);
    detector.relaxed = (int)row[7] & 2;
    detector.update(raw, a, 20, .0025f, bias);
    const Vec3f w = raw - bias.at(20);
    fusion.update(w, a, .0025f);
    vibration.add(a.norm() / kG);
    int next = power.update(now, fabsf(a.norm() / kG - 1), w.norm() / kDeg);
    if (next == 2) next = 1;  // going to sleep is not modelled
    if (mode != next) { packet.n = phase = 0; mode = next; }
    phase += mode ? 10 : 104;
    if (phase < 400) continue;
    phase -= 400;
    if (!packet.n) {
      packet.t_ms = now;
      packet.flags = (mode ? FL_LIFT : 0) | FL_STILL;
      lost = false;
    }
    lost = lost || !((int)row[7] & 1);
    if (!detector.still()) packet.flags &= ~FL_STILL;
    if (bias.count) packet.flags |= FL_CALIB_OK;
    if (a.norm() < .3f * kG) packet.flags |= FL_FREEFALL;
    auto& s = packet.s[packet.n++];
    s = {{quantize(fusion.q0 * 16384), quantize(fusion.q1 * 16384), quantize(fusion.q2 * 16384), quantize(fusion.q3 * 16384)},
         {quantize(a.x / (kG * .000488f)), quantize(a.y / (kG * .000488f)), quantize(a.z / (kG * .000488f))},
         {quantize(raw.x / (kDeg * .07f)), quantize(raw.y / (kDeg * .07f)), quantize(raw.z / (kDeg * .07f))}};
    if (packet.n < 4) continue;
    embed(packet, vibration.word);
    if (!lost) {
      double index = i;
      fwrite(&index, sizeof index, 1, stdout);
      fwrite(&packet, sizeof packet, 1, stdout);
    }
    packet.n = 0;
    ++packet.seq;
  }
}
