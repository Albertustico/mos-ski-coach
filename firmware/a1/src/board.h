// The parts of the A1 behind the interface that main.cpp uses. Pins stand in boards/alto/alto_a1/alto_a1.dts, nowhere else.
#pragma once
#include <string.h>
#include <zephyr/device.h>
#include <zephyr/drivers/adc.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/hwinfo.h>
#include <zephyr/drivers/spi.h>
#include <zephyr/drivers/watchdog.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/reboot.h>

class Board {
 public:
  bool begin(void (*wake)()) {
    wake_ = wake;
    hwinfo_get_reset_cause(&cause_);
    hwinfo_clear_reset_cause();
    const bool measures = !adc_channel_setup_dt(&adc_);    // first: the battery counts even if the rest fails
    wdt_timeout_cfg limit = {};
    limit.window.max = 15000;
    limit.flags = WDT_FLAG_RESET_SOC;
    channel_ = wdt_install_timeout(dog_, &limit);
    if (channel_ < 0 || wdt_setup(dog_, WDT_OPT_PAUSE_HALTED_BY_DBG)) return false;
    if (!measures || gpio_pin_configure_dt(&int_, GPIO_INPUT)) return false;
    gpio_init_callback(&callback_, onLine, BIT(int_.pin));
    self() = this;
    return !gpio_add_callback_dt(&int_, &callback_);
  }
  static bool right() { return IS_ENABLED(CONFIG_ALTO_RIGHT); }
  uint8_t cause() const { return uint8_t(cause_); }
  [[noreturn]] void restart() { sys_reboot(SYS_REBOOT_COLD); }
  void feed() { wdt_feed(dog_, channel_); }

  // ---- motion sensor. One transfer with the address in front, at most 255 bytes: what the SPIM of the nRF52832 takes in one piece.
  bool read(uint8_t reg, uint8_t* to, int n) {
    if (n > int(sizeof in_) - 1) return false;
    out_[0] = reg | 0x80;
    if (!transfer(n + 1)) return false;
    memcpy(to, in_ + 1, n);
    return true;
  }
  bool write(uint8_t reg, uint8_t value) {
    out_[0] = reg; out_[1] = value;
    const bool ok = transfer(2);
    out_[1] = 0;
    return ok;
  }
  // From the 32.768 kHz crystal, in steps of 31 us
  static int64_t micros() { return int64_t(k_ticks_to_us_floor64(k_uptime_ticks())); }
  static void wait(int ms) { k_msleep(ms); }
  bool line() const { return gpio_pin_get_dt(&int_) > 0; }
  // By level and once, so that the processor needs no fast clock while it waits.
  void arm() { gpio_pin_interrupt_configure_dt(&int_, GPIO_INT_LEVEL_ACTIVE); }

  // ---- battery, mV, 0: failed
  int cell() {
    int16_t raw = 0;
    adc_sequence s = {};
    s.buffer = &raw;
    s.buffer_size = sizeof raw;
    if (adc_sequence_init_dt(&adc_, &s)) return 0;
    s.calibrate = measured_++ % 64 == 0;
    if (adc_read_dt(&adc_, &s)) return 0;
    int32_t mv = raw;
    if (raw < 0 || adc_raw_to_millivolts_dt(&adc_, &mv)) return 0;
    return mv * 5 / 2;                                   // R5 1.5 M over R6 1 M
  }

 private:
  static Board*& self() { static Board* b; return b; }
  static void onLine(const device*, gpio_callback*, uint32_t) {
    gpio_pin_interrupt_configure_dt(&self()->int_, GPIO_INT_DISABLE);
    self()->wake_();
  }
  bool transfer(int n) {
    const spi_buf o = {out_, size_t(n)}, i = {in_, size_t(n)};
    const spi_buf_set tx = {&o, 1}, rx = {&i, 1};
    return !spi_transceive_dt(&spi_, &tx, &rx);
  }
  const spi_dt_spec spi_ = SPI_DT_SPEC_GET(DT_NODELABEL(imu), SPI_OP_MODE_CONTROLLER | SPI_WORD_SET(8) | SPI_TRANSFER_MSB);
  const gpio_dt_spec int_ = GPIO_DT_SPEC_GET(DT_NODELABEL(imu), int1_gpios);
  const adc_dt_spec adc_ = ADC_DT_SPEC_GET(DT_PATH(zephyr_user));
  const device* const dog_ = DEVICE_DT_GET(DT_NODELABEL(wdt0));
  gpio_callback callback_ = {};
  void (*wake_)() = nullptr;
  int channel_ = 0;
  unsigned measured_ = 0;
  uint32_t cause_ = 0;
  uint8_t out_[232] = {}, in_[232];
};
