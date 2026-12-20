#include <Wire.h>
#include <SparkFun_BMI270_Arduino_Library.h>
#include <Adafruit_NeoPixel.h>
#include <BLEDevice.h>
#include <BLE2902.h>
#include <Preferences.h>
#include <esp_sleep.h>
#include <atomic>
#include "side_config.h"
#include "gatt.h"
#include "power.h"
using namespace mos;

BMI270 imu;
Adafruit_NeoPixel leds(25,27,NEO_GRB + NEO_KHZ800);
Preferences prefs;
BLECharacteristic *streamChar, *statusChar, *mountChar;
Mahony fusion;
StillDetector detector;
BiasModel bias;
Power power;
Vibration vibration;
ImuPacket packet{};
StatusPacket statusData{MOS_SIDE,MOS_FW_MAJOR,MOS_FW_MINOR};
CalibPacket mountData{{1,0,0,0,1,0,0,0,1},0};
std::atomic<bool> connected(false), advertise(false);
struct Request { uint8_t bytes[40]; size_t length; };
QueueHandle_t requests;
bool streaming=false, healthy=false;
uint32_t offsetMs=0, nextStatus=0, blinkAt=0, savedAt=0;
int phase=0, mode=0;
float temp=20;

class Links : public BLEServerCallbacks {
  void onConnect(BLEServer*) override { connected=true; }
  void onDisconnect(BLEServer*) override { connected=false; advertise=true; }
};
class Writes : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) override {
    auto value=c->getValue();
    Request r{};
    r.length=value.length();
    if (!r.length || (c==mountChar ? r.length!=40 : r.length>5)) return;
    memcpy(r.bytes,value.c_str(),r.length);
    xQueueSend(requests,&r,0);
  }
};

bool configureIMU() {
  Wire.begin(25,21,400000);
  if (imu.beginI2C(0x68) || imu.disableAdvancedPowerSave()) return false;
  bmi2_sens_config cfg[2]{};
  cfg[0].type=BMI2_ACCEL;
  cfg[1].type=BMI2_GYRO;
  if (imu.getConfigs(cfg,2)) return false;
  cfg[0].cfg.acc.odr=BMI2_ACC_ODR_400HZ;
  cfg[0].cfg.acc.range=BMI2_ACC_RANGE_16G;
  cfg[0].cfg.acc.filter_perf=BMI2_PERF_OPT_MODE;
  cfg[1].cfg.gyr.odr=BMI2_GYR_ODR_400HZ;
  cfg[1].cfg.gyr.range=BMI2_GYR_RANGE_2000;
  return imu.setConfigs(cfg,2)==0;
}

void setup() {
  leds.begin();
  leds.clear();
  leds.show();
  if (!prefs.begin("mos")) statusData.err |= ERR_FLASH;
  if (prefs.getBytesLength("mount")==sizeof mountData) prefs.getBytes("mount",&mountData,sizeof mountData);
  if (prefs.getBytesLength("bias")==sizeof bias) prefs.getBytes("bias",&bias,sizeof bias);
  if (!bias.valid()) bias=BiasModel();
  healthy=configureIMU();
  if (!healthy) statusData.err |= ERR_IMU;
  requests=xQueueCreate(12,sizeof(Request));
  BLEDevice::init(MOS_SIDE ? "MOS_RIGHT" : "MOS_LEFT");
  BLEDevice::setMTU(185);
  auto server=BLEDevice::createServer();
  server->setCallbacks(new Links());
  auto service=server->createService(BLEUUID(UUID_SERVICE,16,false));
  streamChar=service->createCharacteristic(BLEUUID(UUID_IMU,16,false),BLECharacteristic::PROPERTY_NOTIFY);
  streamChar->addDescriptor(new BLE2902());
  statusChar=service->createCharacteristic(BLEUUID(UUID_STATUS,16,false),BLECharacteristic::PROPERTY_READ|BLECharacteristic::PROPERTY_NOTIFY);
  statusChar->addDescriptor(new BLE2902());
  statusChar->setValue((uint8_t*)&statusData,sizeof statusData);
  auto control=service->createCharacteristic(BLEUUID(UUID_CONTROL,16,false),BLECharacteristic::PROPERTY_WRITE|BLECharacteristic::PROPERTY_WRITE_NR);
  control->setCallbacks(new Writes());
  mountChar=service->createCharacteristic(BLEUUID(UUID_CALIB,16,false),BLECharacteristic::PROPERTY_READ|BLECharacteristic::PROPERTY_WRITE);
  mountChar->setCallbacks(new Writes());
  mountChar->setValue((uint8_t*)&mountData,sizeof mountData);
  service->start();
  auto adv=BLEDevice::getAdvertising();
  adv->addServiceUUID(service->getUUID());
  adv->setScanResponse(true);
  adv->start();
  power.reset(millis());
}

void pauseUntilMotion() {
  // INT1/2 are NC on C008-B-V11. Poll the on-chip event and gravity vector.
  Vec3f initial(imu.data.accelX,imu.data.accelY,imu.data.accelZ);
  bmi2_sens_config c{};
  c.type=BMI2_ANY_MOTION;
  c.cfg.any_motion.duration=1;
  c.cfg.any_motion.threshold=40;
  c.cfg.any_motion.select_x=c.cfg.any_motion.select_y=c.cfg.any_motion.select_z=1;
  if (imu.enableFeature(BMI2_ANY_MOTION) || imu.setConfig(c) ||
      imu.mapInterruptToPin(BMI2_ANY_MOTION_INT,BMI2_INT1)) {
    power.reset(millis());
    statusData.err |= ERR_IMU;
    return;
  }
  leds.clear();
  leds.show();
  BLEDevice::deinit(false);
  imu.disableFeature(BMI2_GYRO);
  uint16_t flags=0;
  imu.getInterruptStatus(&flags);
  for (;;) {
    esp_sleep_enable_timer_wakeup(40000);
    if (esp_light_sleep_start()!=ESP_OK || imu.getInterruptStatus(&flags) || imu.getSensorData()) break;
    Vec3f current(imu.data.accelX,imu.data.accelY,imu.data.accelZ);
    if ((flags & BMI270_ANY_MOT_STATUS_MASK) || (current-initial).norm()>.035f) break;
  }
  ESP.restart(); // reinitialise Bluetooth, reconnect and sync before streaming
}

void commands(uint32_t now) {
  if (advertise.exchange(false)) {
    streaming=false;
    packet.n=0;
    BLEDevice::startAdvertising();
  }
  Request r;
  while (xQueueReceive(requests,&r,0)) {
    if (r.length==40) {
      memcpy(&mountData,r.bytes,40);
      if (prefs.putBytes("mount",&mountData,40)!=40) statusData.err |= ERR_FLASH;
      continue;
    }
    switch (r.bytes[0]) {
      case CMD_START: streaming=true; packet.n=0; break;
      case CMD_STOP: streaming=false; packet.n=0; break;
      case CMD_TIME_SYNC:
        if (r.length==5) {
          uint32_t phone;
          memcpy(&phone,r.bytes+1,4);
          offsetMs=phone-now;
        }
        break;
      case CMD_BIAS_CAL: detector.force=true; break;
      case CMD_LIFT_MODE: if (r.length==2) detector.relaxed=r.bytes[1]; break;
      case CMD_SLEEP: if (healthy) pauseUntilMotion(); break;
      case CMD_BLINK:
        if (!mode) {
          leds.setPixelColor(12,0,6,2);
          leds.show();
          blinkAt=now;
        }
        break;
    }
  }
  if (blinkAt && (now-blinkAt>350 || mode)) {
    leds.clear();
    leds.show();
    blinkAt=0;
  }
}

int16_t quantize(float v) { return (int16_t)lroundf(fmaxf(-32768,fminf(32767,v))); }

void emitSample(uint32_t now,Vec3f a,Vec3f w) {
  if (!packet.n) {
    packet.t_ms=now+offsetMs;
    packet.flags=(mode ? FL_LIFT : 0) | FL_STILL;
  }
  if (!detector.still()) packet.flags &= ~FL_STILL;
  if (bias.count) packet.flags |= FL_CALIB_OK;
  if (a.norm()<.3f*kG) packet.flags |= FL_FREEFALL;
  auto &s=packet.s[packet.n++];
  s={{quantize(fusion.q0*16384),quantize(fusion.q1*16384),quantize(fusion.q2*16384),quantize(fusion.q3*16384)},
     {quantize(a.x/(kG*.000488f)),quantize(a.y/(kG*.000488f)),quantize(a.z/(kG*.000488f))},
     {quantize(w.x/(kDeg*.07f)),quantize(w.y/(kDeg*.07f)),quantize(w.z/(kDeg*.07f))}};
  if (packet.n==4) {
    embed(packet,vibration.word);
    streamChar->setValue((uint8_t*)&packet,sizeof packet);
    streamChar->notify();
    packet.n=0;
    ++packet.seq;
  }
}

void loop() {
  uint32_t now=millis();
  commands(now);
  if ((int32_t)(now-nextStatus)>=0) {
    nextStatus=now+5000;
    if (healthy && !imu.getTemperature(&temp)) statusData.temp_C=lroundf(temp);
    statusData.state=detector.force ? ST_BIAS_CAL : streaming ? ST_STREAMING : ST_IDLE;
    statusChar->setValue((uint8_t*)&statusData,sizeof statusData);
    if (connected) statusChar->notify();
  }
  if (!healthy) { delay(50); return; }
  uint8_t ready=0;
  if (imu.getStatus(&ready) || !(ready & BMI2_DRDY_ACC) || imu.getSensorData()) {
    delay(1);
    return;
  }
  Vec3f a=Vec3f(imu.data.accelX,imu.data.accelY,imu.data.accelZ)*kG;
  Vec3f raw=Vec3f(imu.data.gyroX,imu.data.gyroY,imu.data.gyroZ)*kDeg;
  bool forced=detector.force;
  if (detector.update(raw,a,temp,.0025f,bias) && (forced || !savedAt || now-savedAt>600000)) {
    if (prefs.putBytes("bias",&bias,sizeof bias)!=sizeof bias) statusData.err |= ERR_FLASH;
    savedAt=now;
  }
  Vec3f w=raw-bias.at(temp);
  fusion.update(w,a,.0025f);
  vibration.add(a.norm()/kG);
  int next=power.update(now,fabsf(a.norm()/kG-1),w.norm()/kDeg);
  if (next==2) { pauseUntilMotion(); return; }
  if (mode!=next) { packet.n=phase=0; mode=next; }
  phase+=mode ? 10 : 104;
  if (phase>=400) {
    phase-=400;
    if (connected && streaming) emitSample(now,a,raw);
  }
}
