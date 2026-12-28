// Runs 400 Hz samples of one boot through the unchanged fusion and packet layout of the firmware.
// stdin: doubles, 8 per sample (time on the sensor clock, accel x y z, gyro x y z, valid). stdout: 88 byte packets.
// Every packet is preceded by one double, the index of its last sample. Lost packets still count in the sequence.
#include <cstdio>
#include "mahony.h"
#include "gatt.h"
#include "power.h"
using namespace mos;

static int16_t quantize(float v) { return (int16_t)lroundf(fmaxf(-32768, fminf(32767, v))); }

int main() {
  Mahony fusion;
  Vibration vibration;
  ImuPacket packet{};
  double row[8];
  bool lost = false;
  int phase = 0;
  for (long i = 0; fread(row, sizeof row, 1, stdin) == 1; i++) {
    Vec3f a(row[1], row[2], row[3]), w(row[4], row[5], row[6]);
    fusion.update(w, a, .0025f);
    vibration.add(a.norm() / kG);
    phase += 104;
    if (phase < 400) continue;
    phase -= 400;
    if (!packet.n) {
      packet.t_ms = (uint32_t)(int64_t)floor(row[0] * 1000);
      packet.flags = FL_CALIB_OK;
      lost = row[7] == 0;
    }
    auto& s = packet.s[packet.n++];
    s = {{quantize(fusion.q0 * 16384), quantize(fusion.q1 * 16384), quantize(fusion.q2 * 16384), quantize(fusion.q3 * 16384)},
         {quantize(a.x / (kG * .000488f)), quantize(a.y / (kG * .000488f)), quantize(a.z / (kG * .000488f))},
         {quantize(w.x / (kDeg * .07f)), quantize(w.y / (kDeg * .07f)), quantize(w.z / (kDeg * .07f))}};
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
