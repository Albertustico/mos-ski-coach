// Do the settings in lsm6ds3.h mean what they should? ST's own driver sets the same things, the registers must end up equal.
// The driver is not part of this repository: run.sh takes the folder with lsm6ds3tr-c_reg.c/.h (github.com/STMicroelectronics/lsm6ds3tr-c-pid).
#include <cstdio>
#include <cstring>
#include "lsm6ds3tr-c_reg.h"
#include "../lsm6ds3.h"

static uint8_t r[128];
static int32_t put(void*, uint8_t a, const uint8_t* v, uint16_t n) { memcpy(r + a, v, n); return 0; }
static int32_t get(void*, uint8_t a, uint8_t* v, uint16_t n) { memcpy(v, r + a, n); return 0; }

int main() {
  stmdev_ctx_t c{}; c.write_reg = put; c.read_reg = get;
  r[0x12] = 4;                                                        // addresses count on by default
  lsm6ds3tr_c_block_data_update_set(&c, 1);
  lsm6ds3tr_c_xl_data_rate_set(&c, LSM6DS3TR_C_XL_ODR_416Hz); lsm6ds3tr_c_xl_full_scale_set(&c, LSM6DS3TR_C_16g);
  lsm6ds3tr_c_gy_data_rate_set(&c, LSM6DS3TR_C_GY_ODR_416Hz); lsm6ds3tr_c_gy_full_scale_set(&c, LSM6DS3TR_C_2000dps);
  lsm6ds3tr_c_fifo_watermark_set(&c, mos416::kWatermark * mos416::kWords);
  lsm6ds3tr_c_fifo_xl_batch_set(&c, LSM6DS3TR_C_FIFO_XL_NO_DEC); lsm6ds3tr_c_fifo_gy_batch_set(&c, LSM6DS3TR_C_FIFO_GY_NO_DEC);
  lsm6ds3tr_c_int1_route_t line{}; line.int1_fth = 1; lsm6ds3tr_c_pin_int1_route_set(&c, line);
  lsm6ds3tr_c_fifo_mode_set(&c, LSM6DS3TR_C_STREAM_MODE); lsm6ds3tr_c_fifo_data_rate_set(&c, LSM6DS3TR_C_FIFO_416Hz);
  int bad = 0;
  for (const auto& s : mos416::kSettings) if (r[s.reg] != s.value) { bad++; printf("register %02x: ST %02x, here %02x\n", s.reg, r[s.reg], s.value); }
  memset(r, 0, sizeof r); uint8_t v;
  lsm6ds3tr_c_fifo_status2_t flags;
  v = mos416::reg::OVER_RUN; memcpy(&flags, &v, 1); bad += !flags.over_run || flags.fifo_full_smart;
  v = mos416::reg::FULL_SOON; memcpy(&flags, &v, 1); bad += !flags.fifo_full_smart || flags.over_run;
  r[0x3B] = 5; r[0x3A] = 7; uint16_t n; lsm6ds3tr_c_fifo_data_level_get(&c, &n); bad += n != 0x507;
  r[0x3C] = 4; r[0x3D] = 0; lsm6ds3tr_c_fifo_pattern_get(&c, &n); bad += n != 4;
  bad += LSM6DS3TR_C_ID != mos416::reg::ID || LSM6DS3TR_C_OUT_TEMP_L != mos416::reg::OUT_TEMP_L || LSM6DS3TR_C_FIFO_DATA_OUT_L != mos416::reg::FIFO_DATA_OUT_L;
  bad += lsm6ds3tr_c_from_fs16g_to_mg(1000) != 488 || lsm6ds3tr_c_from_fs2000dps_to_mdps(1) != 70 || lsm6ds3tr_c_from_lsb_to_celsius(256) != 26;
  printf(bad ? "against ST: %d differences\n" : "same registers as ST's driver\n", bad);
  return bad != 0;
}
