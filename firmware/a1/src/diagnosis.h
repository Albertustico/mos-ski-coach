// For the bench: what went wrong since the start, readable with any Bluetooth tool. The app does not know this characteristic.
#pragma once
#include <stdint.h>

#pragma pack(push, 1)
struct Diagnosis {
  uint8_t version, mode;
  uint8_t chip;                              // WHO_AM_I, 0x6C
  uint8_t reset;                             // why it started, as in Zephyr's hwinfo.h, lowest 8 bits
  uint16_t bus, overruns, uncounted, stalls, settings, frozen, tags;
  uint16_t dropped;                          // packets that became too old
  uint16_t period10ns;                       // measured distance of two readings, nominally 24000 (2.4 ms)
  uint16_t longestPauseMs;                   // between two looks at the FIFO, 600 is too much
  uint32_t uptimeS;
};
#pragma pack(pop)
static_assert(sizeof(Diagnosis) == 28, "fits into any connection that can carry the packets");
