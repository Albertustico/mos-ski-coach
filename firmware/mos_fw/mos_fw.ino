// Mo's Ski Coach sensor firmware - Adafruit Feather nRF52840 Sense
#include <Adafruit_LSM6DS3TRC.h>
#include <Adafruit_LittleFS.h>
#include <InternalFileSystem.h>
#include <Wire.h>
#include <bluefruit.h>

#include "gatt.h"
#include "mahony.h"
#include "power.h"
#include "side_config.h"

using namespace Adafruit_LittleFS_Namespace;

static const char* NAME = MOS_SIDE == 0 ? "MOS_LEFT" : "MOS_RIGHT";
static const uint32_t PERIOD_US = 4808;  // 208 Hz
static const char* BIAS_FILE = "/mos_bias.bin";
static const char* CALIB_FILE = "/mos_calib.bin";
static const uint32_t BIAS_SAVE_INTERVAL_MS = 300000;  // protects the flash

Adafruit_LSM6DS3TRC imu;
BLEService svc(UUID_SERVICE);
BLECharacteristic chImu(UUID_IMU), chCtrl(UUID_CONTROL), chStatus(UUID_STATUS), chCalib(UUID_CALIB);
BLEDis dis;
BLEBas bas;

mos::Mahony ahrs;
mos::BiasModel bias;
mos::StillDetector stillDet;
ImuPacket pkt;
CalibPacket calib = {{1, 0, 0, 0, 1, 0, 0, 0, 1}, 0};

// Set in BLE callbacks, handled in loop(): I2C and flash are only used by one task.
volatile bool wantStream = false, reqBlink = false, reqSleep = false, reqBias = false, reqCalibSave = false;
volatile bool reqWake = false;
volatile int8_t reqLift = -1;
volatile uint8_t decim = 2;  // 208 / 2 = 104 Hz
volatile uint32_t tOffset = 0;

uint8_t state = ST_IDLE, err = 0, sub = 0;
uint16_t seq = 0, battMv = 0;
float tempC = 20;
uint32_t nextUs = 0, lastUs = 0, lastMotionMs = 0, lastStatusMs = 0, lastBiasSaveMs = 0;
bool biasDirty = false;
mos::Vec3f sleepAcc;

// ------------------------------------------------------------------ flash
bool loadFile(const char* path, void* dst, size_t len) {
  File f(InternalFS);
  if (!f.open(path, FILE_O_READ)) return false;
  const bool ok = f.size() == len && f.read(dst, len) == (int)len;
  f.close();
  return ok;
}

bool saveFile(const char* path, const void* src, size_t len) {
  InternalFS.remove(path);  // FILE_O_WRITE appends
  File f(InternalFS);
  if (!f.open(path, FILE_O_WRITE)) return false;
  const bool ok = f.write((const uint8_t*)src, len) == len;
  f.close();
  return ok;
}

void saveBias() {
  if (!saveFile(BIAS_FILE, &bias, sizeof(bias))) err |= ERR_FLASH;
  biasDirty = false;
  lastBiasSaveMs = millis();
}

// ------------------------------------------------------------------ BLE
void onControl(uint16_t, BLECharacteristic*, uint8_t* d, uint16_t len) {
  if (len < 1) return;
  switch (d[0]) {
    case CMD_START: wantStream = true; reqWake = true; break;
    case CMD_STOP: wantStream = false; break;
    case CMD_TIME_SYNC:
      if (len >= 5) {
        uint32_t phone;
        memcpy(&phone, d + 1, 4);
        tOffset = phone - millis();
      }
      break;
    case CMD_BIAS_CAL: reqBias = true; reqWake = true; break;
    case CMD_BLINK: reqBlink = true; break;
    case CMD_SLEEP: reqSleep = true; break;
    case CMD_LIFT_MODE: if (len >= 2) reqLift = d[1] ? 1 : 0; break;
    case CMD_ODR:
      if (len >= 2) decim = d[1] >= 208 ? 1 : (d[1] >= 104 ? 2 : 4);
      break;
  }
}

void onCalib(uint16_t, BLECharacteristic*, uint8_t* d, uint16_t len) {
  if (len != sizeof(CalibPacket)) return;
  memcpy(&calib, d, len);
  reqCalibSave = true;
}

void onConnect(uint16_t h) {
  BLEConnection* c = Bluefruit.Connection(h);
  c->requestDataLengthUpdate();
  c->requestMtuExchange(247);
  reqWake = true;
}

void onDisconnect(uint16_t, uint8_t) { wantStream = false; }

void startAdvertising(bool slow) {
  Bluefruit.Advertising.stop();
  Bluefruit.Advertising.setInterval(slow ? 1600 : 160, 1600);  // units of 0.625 ms: 100 ms / 1 s
  Bluefruit.Advertising.setFastTimeout(60);
  if (!Bluefruit.connected()) Bluefruit.Advertising.start(0);
}

void publishStatus() {
  StatusPacket s = {MOS_SIDE, MOS_FW_MAJOR, MOS_FW_MINOR, (int8_t)constrain(lroundf(tempC), -128, 127),
                    battMv, state, err};
  chStatus.write(&s, sizeof(s));
  if (Bluefruit.connected()) chStatus.notify(&s, sizeof(s));
}

void blink(int n) {
  for (int i = 0; i < n; i++) {
    digitalWrite(LED_BUILTIN, HIGH);
    delay(150);
    digitalWrite(LED_BUILTIN, LOW);
    delay(250);
  }
}

// ------------------------------------------------------------------ IMU
bool startImu() {
  Wire.begin();
  Wire.setClock(400000);
  if (!imu.begin_I2C(0x6A, &Wire) && !imu.begin_I2C(0x6B, &Wire)) return false;
  imu.setAccelRange(LSM6DS_ACCEL_RANGE_16_G);
  imu.setGyroRange(LSM6DS_GYRO_RANGE_2000_DPS);
  imu.setAccelDataRate(LSM6DS_RATE_208_HZ);
  imu.setGyroDataRate(LSM6DS_RATE_208_HZ);
  return true;
}

void readImu(mos::Vec3f& a, mos::Vec3f& g) {
  sensors_event_t ea, eg, et;
  imu.getEvent(&ea, &eg, &et);
  const float ka = 0.488e-3f * mos::kG, kg = 0.070f * mos::kDeg;
  a = {imu.rawAccX * ka, imu.rawAccY * ka, imu.rawAccZ * ka};
  g = {imu.rawGyroX * kg, imu.rawGyroY * kg, imu.rawGyroZ * kg};
  tempC = et.temperature;
}

void enterSleep() {
  if (biasDirty) saveBias();
  mos::Vec3f g;
  readImu(sleepAcc, g);
  imu.setGyroDataRate(LSM6DS_RATE_SHUTDOWN);
  imu.setAccelDataRate(LSM6DS_RATE_12_5_HZ);
  state = ST_SLEEP;
  publishStatus();
  startAdvertising(true);
}

void leaveSleep() {
  imu.setAccelDataRate(LSM6DS_RATE_208_HZ);
  imu.setGyroDataRate(LSM6DS_RATE_208_HZ);
  delay(80);  // gyro start-up time
  ahrs.reset();
  sub = 0;
  pkt.n = 0;
  lastMotionMs = millis();
  nextUs = lastUs = micros();
  state = ST_IDLE;
  startAdvertising(false);
}

// ------------------------------------------------------------------ setup
void setup() {
  pinMode(LED_BUILTIN, OUTPUT);
  digitalWrite(LED_BUILTIN, LOW);

  InternalFS.begin();
  mos::BiasModel stored;
  if (loadFile(BIAS_FILE, &stored, sizeof(stored)) && stored.valid()) bias = stored;
  CalibPacket c;
  if (loadFile(CALIB_FILE, &c, sizeof(c))) calib = c;

  if (!startImu()) err |= ERR_IMU;
  battMv = readBatteryMv();

  Bluefruit.configPrphConn(247, BLE_GAP_EVENT_LENGTH_DEFAULT, 6, BLE_GATTC_WRITE_CMD_TX_QUEUE_SIZE_DEFAULT);
  Bluefruit.autoConnLed(false);
  Bluefruit.begin();
  Bluefruit.setTxPower(0);
  Bluefruit.setName(NAME);
  Bluefruit.Periph.setConnInterval(12, 24);  // 15-30 ms
  Bluefruit.Periph.setConnectCallback(onConnect);
  Bluefruit.Periph.setDisconnectCallback(onDisconnect);

  char fw[8];
  snprintf(fw, sizeof(fw), "%d.%d", MOS_FW_MAJOR, MOS_FW_MINOR);
  dis.setManufacturer("Mo's");
  dis.setModel("MSC-1");
  dis.setFirmwareRev(fw);
  dis.begin();

  svc.begin();
  chImu.setProperties(CHR_PROPS_NOTIFY);
  chImu.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  chImu.setFixedLen(sizeof(ImuPacket));
  chImu.begin();
  chCtrl.setProperties(CHR_PROPS_WRITE | CHR_PROPS_WRITE_WO_RESP);
  chCtrl.setPermission(SECMODE_NO_ACCESS, SECMODE_OPEN);
  chCtrl.setMaxLen(8);
  chCtrl.setWriteCallback(onControl);
  chCtrl.begin();
  chStatus.setProperties(CHR_PROPS_READ | CHR_PROPS_NOTIFY);
  chStatus.setPermission(SECMODE_OPEN, SECMODE_NO_ACCESS);
  chStatus.setFixedLen(sizeof(StatusPacket));
  chStatus.begin();
  chCalib.setProperties(CHR_PROPS_READ | CHR_PROPS_WRITE);
  chCalib.setPermission(SECMODE_OPEN, SECMODE_OPEN);
  chCalib.setFixedLen(sizeof(CalibPacket));
  chCalib.setWriteCallback(onCalib);
  chCalib.begin();
  chCalib.write(&calib, sizeof(calib));
  bas.begin();
  bas.write(batteryPercent(battMv));

  Bluefruit.Advertising.addFlags(BLE_GAP_ADV_FLAGS_LE_ONLY_GENERAL_DISC_MODE);
  Bluefruit.Advertising.addService(svc);
  Bluefruit.ScanResponse.addName();
  Bluefruit.Advertising.restartOnDisconnect(true);
  startAdvertising(false);

  blink(MOS_SIDE == 0 ? 1 : 2);
  publishStatus();
  lastMotionMs = millis();
  nextUs = lastUs = micros();
}

// ------------------------------------------------------------------ loop
void handleRequests() {
  if (reqBlink) {
    reqBlink = false;
    blink(MOS_SIDE == 0 ? 1 : 2);
    nextUs = lastUs = micros();
  }
  if (reqLift >= 0) {
    stillDet.relaxed = reqLift == 1;
    reqLift = -1;
  }
  if (reqCalibSave) {
    reqCalibSave = false;
    if (!saveFile(CALIB_FILE, &calib, sizeof(calib))) err |= ERR_FLASH;
  }
  if (reqBias) {
    reqBias = false;
    stillDet.force = true;
  }
  const uint32_t now = millis();
  if (now - lastStatusMs >= 10000) {
    lastStatusMs = now;
    battMv = readBatteryMv();
    err = battMv < BATT_LOW_MV ? (err | ERR_BATT_LOW) : (err & ~ERR_BATT_LOW);
    const uint8_t pct = batteryPercent(battMv);
    bas.write(pct);
    if (Bluefruit.connected()) bas.notify(pct);
    publishStatus();
  }
}

void loop() {
  handleRequests();
  if (err & ERR_IMU) {  // retry instead of hanging, the app shows the error bit
    delay(2000);
    if (startImu()) {
      err &= ~ERR_IMU;
      nextUs = lastUs = micros();
    }
    return;
  }

  if (state == ST_SLEEP) {
    delay(100);
    mos::Vec3f a, g;
    readImu(a, g);
    reqSleep = false;
    if (reqWake || (a - sleepAcc).norm() > WAKE_DELTA_G * mos::kG) {
      reqWake = false;
      leaveSleep();
    }
    return;
  }
  reqWake = false;

  const int32_t wait = (int32_t)(nextUs - micros());
  if (wait > 1500) {
    delay(1);
    return;
  }
  if (wait > 0) delayMicroseconds(wait);
  const uint32_t nowUs = micros();
  nextUs += PERIOD_US;
  if ((int32_t)(nowUs - nextUs) > 20000) nextUs = nowUs + PERIOD_US;  // resync after a stall
  const float dt = constrain((nowUs - lastUs) * 1e-6f, 0.003f, 0.008f);
  lastUs = nowUs;

  mos::Vec3f a, g;
  readImu(a, g);
  if (stillDet.update(g, a, tempC, dt, bias)) {
    ahrs.clearIntegral();
    biasDirty = true;
  }
  ahrs.update(g - bias.at(tempC), a, dt);

  const uint32_t nowMs = millis();
  if (!stillDet.still()) lastMotionMs = nowMs;
  if (biasDirty && stillDet.still() && (lastBiasSaveMs == 0 || nowMs - lastBiasSaveMs > BIAS_SAVE_INTERVAL_MS)) saveBias();
  state = stillDet.force ? ST_BIAS_CAL : (wantStream ? ST_STREAMING : ST_IDLE);

  if (reqSleep || nowMs - lastMotionMs > SLEEP_AFTER_MS) {
    reqSleep = false;
    enterSleep();
    return;
  }

  if (!wantStream || ++sub < decim) return;
  sub = 0;
  if (pkt.n == 0) pkt.t_ms = nowMs + tOffset;
  ImuSample& s = pkt.s[pkt.n++];
  const float q[4] = {ahrs.q0, ahrs.q1, ahrs.q2, ahrs.q3};
  for (int i = 0; i < 4; i++) s.q[i] = (int16_t)lroundf(q[i] * 16384.0f);
  s.a[0] = imu.rawAccX; s.a[1] = imu.rawAccY; s.a[2] = imu.rawAccZ;
  s.g[0] = imu.rawGyroX; s.g[1] = imu.rawGyroY; s.g[2] = imu.rawGyroZ;
  if (pkt.n == 4) {
    pkt.seq = seq++;
    pkt.flags = (stillDet.still() ? FL_STILL : 0) | (bias.count > 0 ? FL_CALIB_OK : 0) |
                (a.norm() < 0.3f * mos::kG ? FL_FREEFALL : 0);
    chImu.notify(&pkt, sizeof(pkt));
    pkt.n = 0;
  }
}
