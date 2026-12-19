// Battery measurement and sleep thresholds.
#pragma once
#include <Arduino.h>

static const uint32_t SLEEP_AFTER_MS = 120000;  // no motion for 120 s
static const float WAKE_DELTA_G = 0.08f;
static const uint16_t BATT_LOW_MV = 3550;  // about 15 %

inline uint16_t readBatteryMv() {
  analogReference(AR_INTERNAL_3_0);
  analogReadResolution(12);
  delayMicroseconds(50);
  uint32_t raw = 0;
  for (int i = 0; i < 4; i++) raw += analogRead(PIN_VBAT);
  return (uint16_t)(raw / 4.0f * 0.73242188f * 2.0f);  // divider 0.5
}

// Typical LiPo discharge curve at a low load.
inline uint8_t batteryPercent(uint16_t mv) {
  static const uint16_t V[] = {3300, 3500, 3600, 3680, 3740, 3770, 3800, 3850, 3920, 4000, 4080, 4170};
  static const uint8_t P[] = {0, 10, 20, 25, 30, 40, 50, 60, 70, 80, 90, 100};
  const int n = sizeof(P);
  if (mv <= V[0]) return 0;
  for (int i = 1; i < n; i++)
    if (mv <= V[i]) return P[i - 1] + (uint32_t)(P[i] - P[i - 1]) * (mv - V[i - 1]) / (V[i] - V[i - 1]);
  return 100;
}
