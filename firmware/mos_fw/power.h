#pragma once
#include "mahony.h"

struct Power {
  uint32_t active, moving;
  void reset(uint32_t now) { active = moving = now; }
  int update(uint32_t now, float dynamicG, float rateDps) {
    // A long gentle turn has little acceleration, but it turns.
    if (dynamicG >= .15f || rateDps >= 20) active = now;
    if (dynamicG >= .03f || rateDps >= 3) moving = now;
    return now - moving > 180000 ? 2 : now - active > 12000 ? 1 : 0;
  }
};

struct Vibration {
  float baseline = 1, energy = 0;
  int samples = 0, crossings = 0, sign = 0;
  uint16_t word = 0;
  // The readings were interrupted. The last complete window stays.
  void restart() { energy = 0; samples = crossings = sign = 0; }
  void add(float g) {
    baseline += .25f * (g - baseline);
    float ac = g - baseline;
    energy += ac * ac;
    int side = ac > .008f ? 1 : ac < -.008f ? -1 : 0;
    if (side && side == -sign) ++crossings;
    if (side) sign = side;
    if (++samples == 100) {
      int rms = lroundf(250 * sqrtf(energy / samples));
      word = (rms > 255 ? 255 : rms) | ((crossings > 63 ? 255 : crossings * 4) << 8);
      energy = 0;
      samples = crossings = 0;
    }
  }
};
