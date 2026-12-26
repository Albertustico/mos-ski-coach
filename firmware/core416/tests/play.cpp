// Plays a ride through the simulated chip, the FIFO reader and the core. argv: what the oscillator makes of 416 Hz, seed, longest delay
// of the processor in us. stdin: doubles, 8 per reading of the chip (true time in s, accel x y z in m/s^2, gyro x y z in rad/s, 2 = the
// app allows generous learning), one row per period of the oscillator. stdout: one double (true time the packet leaves) + 88 bytes.
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>
#include "chip.h"
using namespace mos416;

int main(int, char** v) {
  std::vector<double> rows;
  double row[8];
  while (fread(row, sizeof row, 1, stdin) == 1) rows.insert(rows.end(), row, row + 8);
  const size_t n = rows.size() / 8;
  if (!n) return 1;
  std::mt19937 rnd(atoi(v[2]));
  const int late = atoi(v[3]);
  Chip chip;
  chip.odr = atof(v[1]);
  const double first = rows[0], lead = 2;                  // s: the sensor is switched on before the ride and sees its beginning backwards
  auto at = [&](double t) { const double i = (t - lead) * chip.odr; return size_t(fmin(fabs(i) + .5, n - 1)); };
  chip.world = [&](double t) {
    const double* r = &rows[at(t) * 8];
    Raw x;
    for (int j = 0; j < 3; j++) {
      x.a[j] = int16_t(lround(fmax(-32768, fmin(32767, r[1 + j] / kAccLsb))));
      x.g[j] = int16_t(lround(fmax(-32768, fmin(32767, r[4 + j] / kGyroLsb))));
    }
    return x;
  };
  Core core;
  core.temperature = 20;
  Fifo<Chip> fifo(chip);
  const int64_t end = int64_t((lead + n / chip.odr) * 1e6);
  bool begun = false, relaxed = false;
  while (chip.t < end) {
    chip.run(chip.t + 100);
    if (!begun && chip.t >= lead * 1e6) {
      begun = true;
      const uint32_t phone = uint32_t(int64_t(first * 1000));
      const uint8_t sync[5] = {3, uint8_t(phone), uint8_t(phone >> 8), uint8_t(phone >> 16), uint8_t(phone >> 24)}, go = 1;
      core.command(sync, 5, uint32_t(chip.t / 1000));
      core.command(&go, 1, 0);
    }
    const bool now = int(rows[at(chip.t * 1e-6) * 8 + 7]) & 2;
    if (now != relaxed) { relaxed = now; const uint8_t b[2] = {8, now}; core.command(b, 2, 0); }
    if (!chip.watermark() && fifo.healthy()) continue;
    if (late) chip.run(chip.t + rnd() % late);
    fifo.service(core, [&](const ImuPacket& p) {
      const double t = chip.t * 1e-6 - lead + first;
      fwrite(&t, sizeof t, 1, stdout);
      fwrite(&p, sizeof p, 1, stdout);
    });
  }
  const Trouble& x = fifo.trouble;
  if (x.bus + x.overruns + x.misaligned + x.uncounted + x.stalls + x.settings) { fprintf(stderr, "trouble in the FIFO\n"); return 1; }
}
