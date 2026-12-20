// BLE contract with the iOS app (MosBLE/Protocol.swift must match).
#pragma once
#include <stdint.h>

#define MOS_FW_MAJOR 2
#define MOS_FW_MINOR 2

// 6D6F73xx-5A1E-4C0A-9B7E-2F3C4D5E6F70, little endian byte order
#define MOS_UUID(xx) \
  { 0x70, 0x6F, 0x5E, 0x4D, 0x3C, 0x2F, 0x7E, 0x9B, 0x0A, 0x4C, 0x1E, 0x5A, xx, 0x73, 0x6F, 0x6D }

static uint8_t UUID_SERVICE[16] = MOS_UUID(0x00);
static uint8_t UUID_IMU[16] = MOS_UUID(0x01);
static uint8_t UUID_CONTROL[16] = MOS_UUID(0x02);
static uint8_t UUID_STATUS[16] = MOS_UUID(0x03);
static uint8_t UUID_CALIB[16] = MOS_UUID(0x04);

enum Cmd : uint8_t {
  CMD_START = 0x01,
  CMD_STOP = 0x02,
  CMD_TIME_SYNC = 0x03,  // u32 phone_ms
  CMD_BIAS_CAL = 0x04,
  CMD_BLINK = 0x05,
  CMD_SLEEP = 0x06,
  CMD_LIFT_MODE = 0x08,  // u8 0/1
  CMD_ODR = 0x10,        // u8 52/104/208
};

enum State : uint8_t { ST_IDLE = 0, ST_STREAMING = 1, ST_BIAS_CAL = 2, ST_SLEEP = 3 };
enum Err : uint8_t { ERR_IMU = 1, ERR_BATT_LOW = 2, ERR_FLASH = 4 };
enum Flag : uint8_t { FL_STILL = 1, FL_CALIB_OK = 2, FL_FREEFALL = 4, FL_LIFT = 8, FL_VIB = 128 };

#pragma pack(push, 1)
struct ImuSample {
  int16_t q[4];  // Q14, 16384 = 1.0
  int16_t a[3];  // 0.488 mg/LSB
  int16_t g[3];  // 70 mdps/LSB
};
struct ImuPacket {
  uint16_t seq;
  uint32_t t_ms;  // time of the FIRST sample, phone clock after command 0x03
  uint8_t flags;
  uint8_t n;
  ImuSample s[4];
};
inline void embed(ImuPacket &packet, uint16_t word) {
  packet.flags |= FL_VIB;
  for (int j=0; j<16; ++j) {
    auto &q = packet.s[j/4].q[j%4];
    q = (q & ~1) | ((word >> j) & 1);
  }
}
struct StatusPacket {
  uint8_t side, fw_major, fw_minor;
  int8_t temp_C;
  uint16_t batt_mV;
  uint8_t state, err, percent;
};
struct CalibPacket {
  float R_BS[9];  // row-major
  float theta0;
};
#pragma pack(pop)

static_assert(sizeof(ImuPacket) == 88, "IMU packet must be 88 bytes");
static_assert(sizeof(StatusPacket) == 9, "status must be 9 bytes");
static_assert(sizeof(CalibPacket) == 40, "calibration must be 40 bytes");
