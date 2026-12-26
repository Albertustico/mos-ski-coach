// Do the settings in lsm6dsox.h mean what they should? ST's own driver sets the same things, the registers must end up equal.
// The driver is not part of this repository: run.sh takes the folder with lsm6dsox_reg.c/.h (github.com/STMicroelectronics/lsm6dsox-pid).
#include <cstdio>
#include <cstring>
#include "lsm6dsox_reg.h"
#include "../src/lsm6dsox.h"

static uint8_t r[128], embedded[128];                                  // register 1 switches to a second set of registers
static uint8_t* at(uint8_t a) { return (a != 1 && r[1] & 0x80 ? embedded : r) + a; }
static int32_t put(void*, uint8_t a, const uint8_t* v, uint16_t n) { memcpy(at(a), v, n); return 0; }
static int32_t get(void*, uint8_t a, uint8_t* v, uint16_t n) { memcpy(v, at(a), n); return 0; }
static int bad = 0;
template <int N> static void same(const char* what, const a1::Setting (&set)[N]) {
  for (const auto& s : set) if (r[s.reg] != s.value) { bad++; printf("%s, register %02x: ST %02x, here %02x\n", what, s.reg, r[s.reg], s.value); }
}

int main() {
  stmdev_ctx_t c{}; c.write_reg = put; c.read_reg = get;
  auto fresh = [&] {
    memset(r, 0, sizeof r); r[0x12] = 4; r[0x18] = 0xE0;               // after a reset
    lsm6dsox_block_data_update_set(&c, 1);
    lsm6dsox_i2c_interface_set(&c, LSM6DSOX_I2C_DISABLE);
    lsm6dsox_i3c_disable_set(&c, LSM6DSOX_I3C_DISABLE);
    same("common", a1::kCommon);
  };
  fresh();
  lsm6dsox_timestamp_set(&c, 1);
  lsm6dsox_xl_full_scale_set(&c, LSM6DSOX_16g); lsm6dsox_xl_data_rate_set(&c, LSM6DSOX_XL_ODR_417Hz);
  lsm6dsox_gy_full_scale_set(&c, LSM6DSOX_2000dps); lsm6dsox_gy_data_rate_set(&c, LSM6DSOX_GY_ODR_417Hz);
  lsm6dsox_fifo_watermark_set(&c, a1::kWatermark);
  lsm6dsox_fifo_xl_batch_set(&c, LSM6DSOX_XL_BATCHED_AT_417Hz); lsm6dsox_fifo_gy_batch_set(&c, LSM6DSOX_GY_BATCHED_AT_417Hz);
  lsm6dsox_fifo_timestamp_decimation_set(&c, LSM6DSOX_DEC_8);
  lsm6dsox_pin_int1_route_t line{}; line.fifo_th = 1; lsm6dsox_pin_int1_route_set(&c, line);
  lsm6dsox_fifo_mode_set(&c, LSM6DSOX_STREAM_MODE);
  same("measure", a1::kMeasure);
  fresh();
  lsm6dsox_xl_power_mode_set(&c, LSM6DSOX_LOW_NORMAL_POWER_MD);
  lsm6dsox_int_notification_set(&c, LSM6DSOX_ALL_INT_LATCHED);
  lsm6dsox_wkup_ths_weight_set(&c, LSM6DSOX_LSb_FS_DIV_256); lsm6dsox_wkup_threshold_set(&c, 5); lsm6dsox_wkup_dur_set(&c, 0);
  lsm6dsox_xl_hp_path_internal_set(&c, LSM6DSOX_USE_SLOPE);
  line = {}; line.wake_up = 1; lsm6dsox_pin_int1_route_set(&c, line);
  lsm6dsox_xl_full_scale_set(&c, LSM6DSOX_2g); lsm6dsox_xl_data_rate_set(&c, LSM6DSOX_XL_ODR_26Hz);
  same("watch", a1::kWatch);

  auto expect = [&](bool ok, const char* what) { if (!ok) { bad++; printf("%s\n", what); } };
  memset(r, 0, sizeof r); uint16_t n;
  r[0x3A] = 0x00; r[0x3B] = 0x02; lsm6dsox_fifo_data_level_get(&c, &n); expect(n == a1::kDepth, "fill level");
  uint8_t v = 0x40, f; r[0x3B] = v; lsm6dsox_fifo_ovr_flag_get(&c, &f); expect(f, "overrun");
  lsm6dsox_fifo_status2_t s2; v = 0x08; memcpy(&s2, &v, 1); expect(s2.over_run_latched, "latched overrun");
  lsm6dsox_wake_up_src_t src; v = a1::reg::WOKE; memcpy(&src, &v, 1); expect(src.wu_ia, "wake up");
  lsm6dsox_fifo_data_out_tag_t tag; v = 4 << 3 | 3 << 1; memcpy(&tag, &v, 1); expect(tag.tag_sensor == 4 && tag.tag_cnt == 3, "tag");
  expect(int(LSM6DSOX_GYRO_NC_TAG) == a1::kGyro && int(LSM6DSOX_XL_NC_TAG) == a1::kAccel && int(LSM6DSOX_TIMESTAMP_TAG) == a1::kTime && int(LSM6DSOX_CFG_CHANGE_TAG) == a1::kChange, "tags");
  expect(LSM6DSOX_ID == a1::reg::ID && LSM6DSOX_FIFO_DATA_OUT_TAG == a1::reg::FIFO_DATA_OUT_TAG && LSM6DSOX_OUT_TEMP_L == a1::reg::OUT_TEMP_L && LSM6DSOX_WAKE_UP_SRC == a1::reg::WAKE_UP_SRC, "addresses");
  expect(lsm6dsox_from_fs16_to_mg(1000) == 488 && lsm6dsox_from_fs2000_to_mdps(1) == 70 && lsm6dsox_from_lsb_to_celsius(256) == 26, "units");
  expect(lsm6dsox_from_lsb_to_nsec(a1::kTicks) == 2400000, "time stamp");
  printf(bad ? "against ST: %d differences\n" : "same registers as ST's driver\n", bad);
  return bad != 0;
}
