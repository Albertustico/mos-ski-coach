#include <Wire.h>
#include <M5GFX.h>
#include <BLEDevice.h>
#include <BLE2902.h>
#include <Preferences.h>
#include <esp_sleep.h>
#include <esp_timer.h>
#include <esp_rom_sys.h>
#include <atomic>
#include "side_config.h"
#include "gatt.h"
#include "power.h"
#include "capsule.h"
#include "stream.h"
#include "health.h"
using namespace mos;

M5GFX screen;
bool lastBLE=false;
Capsule capsule;
uint32_t syncAt=0, lastTick=0, lastPaint=0;
bool ticked=false;
int64_t due=0;                          // when the next reading is planned
Preferences prefs;
BLEServer *server;
BLECharacteristic *streamChar, *statusChar, *mountChar;
Attitude attitude;
StillDetector detector;
BiasModel bias;
Power power;
Vibration vibration;
SampleGrid stream;
ImuWatch watch;
BatteryFilter cell;
LoadWatch load;
PanelRest panel;
ImuPacket packet{};
StatusPacket statusData{MOS_SIDE,MOS_FW_MAJOR,MOS_FW_MINOR};
CalibPacket mountData{{1,0,0,0,1,0,0,0,1},0};
std::atomic<bool> connected(false), advertise(false);
std::atomic<uint32_t> links(0);
struct Request { uint8_t bytes[40]; size_t length; uint32_t at; };
QueueHandle_t requests;
esp_timer_handle_t ticker=nullptr;
TaskHandle_t reader=nullptr;
esp_bd_addr_t phone;
bool streaming=false, healthy=false, idle=false, fastAdvertising=true, biasDirty=false;
uint32_t offsetMs=0, nextStatus=0, blinkAt=0, savedAt=0, repairAt=0, linkedAt=0, alone=0, linkSeen=0, tunedLink=0;
int64_t lastReading=0;
int mode=0;
float temp=20;

class Links : public BLEServerCallbacks {
  void onConnect(BLEServer*,esp_ble_gatts_cb_param_t *p) override {
    memcpy(phone,p->connect.remote_bda,sizeof phone);
    ++links;
    connected=true;
  }
  void onDisconnect(BLEServer*) override { advertise=true; connected=false; }
};
class Writes : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) override {
    auto value=c->getValue();
    Request r{};
    r.at=millis();                      // the time sync counts from its arrival
    r.length=value.length();
    if (!r.length || (c==mountChar ? r.length!=40 : r.length>5)) return;
    memcpy(r.bytes,value.c_str(),r.length);
    xQueueSend(requests,&r,0);
  }
};

bool regWrite(uint8_t r,uint8_t v){
  Wire.beginTransmission(0x68); Wire.write(r); Wire.write(v);
  return Wire.endTransmission()==0;
}
bool regRead(uint8_t r,uint8_t *b,size_t n){
  Wire.beginTransmission(0x68); Wire.write(r);
  if(Wire.endTransmission(false) || Wire.requestFrom((uint8_t)0x68,n)!=n) return false;
  return Wire.readBytes(b,n)==n;
}
bool configureIMU(){
  Wire.begin(21,22,400000);
  uint8_t id;
  // The reset comes first: a sensor that hangs may not even answer the question for its name.
  regWrite(0x6B,0x80);
  delay(100);
  if(!regRead(0x75,&id,1)||id!=0x19) return false;
  // 1 kHz source, filtered before the 400 Hz host readout.
  return regWrite(0x6B,1)&&regWrite(0x6C,0)&&regWrite(0x19,0)&&
    regWrite(0x1A,1)&&regWrite(0x1B,0x18)&&regWrite(0x1C,0x18)&&regWrite(0x1D,1);
}
bool measure(Vec3f &a,Vec3f &w,bool *railed=nullptr){
  uint8_t b[14];
  if(!regRead(0x3B,b,14)) { watch.miss(); return false; }
  watch.got(b);
  auto val=[&](int i){return (int16_t)(b[i]<<8|b[i+1]);};
  a=Vec3f(val(0),val(2),val(4))*(kG/2048);
  w=Vec3f(val(8),val(10),val(12))*(kDeg/16.4f);
  temp=25+val(6)/326.8f;
  if(railed) {
    *railed=false;
    for(int i : {0,2,4,8,10,12}) if(abs(val(i))>=32700) *railed=true;
  }
  return true;
}
void battery(){
  cell.add(2*analogReadMilliVolts(38)); // 2:1 divider
  statusData.batt_mV=cell.value();
  statusData.percent=constrain(((int)statusData.batt_mV-3300)/9,0,100);
  if(statusData.percent<=20) statusData.err|=ERR_BATT_LOW;
  else statusData.err&=~ERR_BATT_LOW;
}
// Display centre Y ~= -8 mm, guide centre -15 mm. Cover both possible
// portrait origins. Blank the backlight before changing the hidden pixels.
void paint(uint32_t now) {
  static Capsule::Light target=Capsule::dark;
  static int row=224, level=0, brightness=0;
  if(now-lastPaint>=25) {
    lastPaint=now;
    bool linked=connected.load();
    if(linked && !lastBLE) syncAt=now;
    lastBLE=linked;
    if(now-syncAt>60000) linked=false;  // a minute of flashes is enough, the app shows the connection
    bool riding=streaming && mode==0 && !detector.still();
    auto light=capsule.light(now-syncAt,riding,linked,statusData.batt_mV);
    if(blinkAt && !riding) light=Capsule::syncBlue;
    level=0;
    if(light==Capsule::amber) level=30+abs(100-int(now%2400)/12);
    if(light==Capsule::syncBlue) level=128;
    if(light==Capsule::fullWhite) level=70;
    // behind a dark backlight the old picture may stay
    if(light!=Capsule::dark && target!=light) { target=light; row=0; }
    switch(panel.update(now,level>0)) {
      case PanelRest::sleep: screen.setBrightness(brightness=0); screen.sleep(); break;
      case PanelRest::wake: screen.wakeup(); screen.setBrightness(brightness=0); break;
      case PanelRest::stay: break;
    }
  }
  int output=row==224 && panel.ready(now) ? level : 0;
  if(output!=brightness) { screen.setBrightness(output); brightness=output; }
  if(row==224 || !panel.ready(now) || (healthy && due-esp_timer_get_time()<700)) return;
  uint16_t color=target==Capsule::amber ? screen.color565(255,123,12) :
    target==Capsule::syncBlue ? screen.color565(56,189,248) :
    target==Capsule::fullWhite ? screen.color565(201,239,255) : TFT_BLACK;
  screen.fillRect(screen.width()/2-32,screen.height()/2-112+row,64,16,color);
  row+=16;
}

// Wakes the reading task. In between the processor sleeps instead of asking for the time.
void onTick(void*) { xTaskNotifyGive(reader); }
void pace(int32_t us) {
  esp_timer_stop(ticker);
  esp_timer_start_periodic(ticker,us);
}
// Fast for the first half minute, then rarely: the values that Apple names in QA1931.
void announce(bool fast) {
  auto adv=BLEDevice::getAdvertising();
  adv->stop();
  adv->setMinInterval(fast ? 32 : 244); // 20 ms, 152.5 ms
  adv->setMaxInterval(fast ? 32 : 244);
  adv->start();
  fastAdvertising=fast;
}

void setup() {
  // Radio, I2C and display get their clock from the 80 MHz bus either way. It has to happen before Bluetooth starts:
  // 240 MHz runs on another PLL setting, so only 160 MHz can still be reached later.
  setCpuFrequencyMhz(80);
  pinMode(4,OUTPUT); digitalWrite(4,HIGH);
  pinMode(19,OUTPUT); digitalWrite(19,LOW);
  pinMode(35,INPUT);
  pinMode(3,INPUT_PULLDOWN);
  screen.init(); screen.setRotation(0); screen.setBrightness(0);
  screen.fillScreen(TFT_BLACK);
  statusData.temp_C=INT8_MIN;
  for(int i=0;i<BatteryFilter::kSize;i++) battery();
  if (!prefs.begin("mos")) statusData.err |= ERR_FLASH;
  if (prefs.getBytesLength("mount")==sizeof mountData) prefs.getBytes("mount",&mountData,sizeof mountData);
  if (prefs.getBytesLength("bias")==sizeof bias) prefs.getBytes("bias",&bias,sizeof bias);
  if (!bias.valid()) bias=BiasModel();
  healthy=configureIMU();
  if (!healthy) statusData.err |= ERR_IMU;
  requests=xQueueCreate(12,sizeof(Request));
  BLEDevice::init(MOS_SIDE ? "MOS_RIGHT" : "MOS_LEFT");
  BLEDevice::setMTU(185);
  server=BLEDevice::createServer();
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
  announce(true);
  alone=millis();
  power.reset(alone);
  reader=xTaskGetCurrentTaskHandle();
  esp_timer_create_args_t args={};
  args.callback=onTick;
  args.name="imu";
  if (esp_timer_create(&args,&ticker)!=ESP_OK) ESP.restart();
  pace(kTickUs);
  enableLoopWDT();                      // a loop that hangs for 5 s restarts the sensor
}

// Writing to the flash memory stops the processor for a moment. So not while recording.
void saveBias(uint32_t now) {
  if (prefs.putBytes("bias",&bias,sizeof bias)!=sizeof bias) statusData.err |= ERR_FLASH;
  savedAt=now;
  biasDirty=false;
}

// Readings are missing or the rate changes. Nothing may reach across: the next packet starts later, and the app
// sees that in its time.
void interrupt() {
  packet.n=0;
  stream.restart();
  vibration.restart();
  detector.reset();
}

void pauseUntilMotion(){
  Vec3f initial,w,current;
  if(!measure(initial,w)) return;
  if(biasDirty) saveBias(millis());
  disableLoopWDT();
  esp_timer_stop(ticker);
  screen.setBrightness(0); if(!panel.asleep) screen.sleep();
  BLEDevice::deinit(false);
  regWrite(0x6C,7);
  esp_sleep_enable_timer_wakeup(250000);
  while(esp_light_sleep_start()==ESP_OK && digitalRead(35) && measure(current,w)
        && !digitalRead(3) && (current-initial).norm()<.035f*kG) {}
  ESP.restart();
}

void commands(uint32_t now) {
  if (advertise.exchange(false)) {
    streaming=false;
    detector.relaxed=false;             // the app sends it again
    interrupt();
    alone=now;
    announce(true);
  }
  uint32_t link=links.load();
  if (link!=linkSeen) {
    linkSeen=link; linkedAt=now;
    // should a change of the interval have crossed the connection, it would go on calling
    if (connected) BLEDevice::getAdvertising()->stop();
  }
  if (connected && tunedLink!=link && now-linkedAt>=3000) {
    // 30 to 45 ms, no skipped events, 2 s until a silent link counts as lost. The iPhone may refuse.
    tunedLink=link;
    server->updateConnParams(phone,24,36,0,200);
  }
  if (!connected && fastAdvertising && now-alone>=30000) announce(false);
  Request r;
  while (xQueueReceive(requests,&r,0)) {
    if (r.length==40) {
      if (!memcmp(&mountData,r.bytes,40)) continue;
      memcpy(&mountData,r.bytes,40);
      if (prefs.putBytes("mount",&mountData,40)!=40) statusData.err |= ERR_FLASH;
      continue;
    }
    switch (r.bytes[0]) {
      case CMD_START: streaming=true; packet.n=0; stream.restart(); break;
      case CMD_STOP: streaming=false; packet.n=0; power.reset(now); break;
      case CMD_TIME_SYNC:
        if (r.length==5) {
          uint32_t clock;
          memcpy(&clock,r.bytes+1,4);
          offsetMs=clock-r.at;
        }
        break;
      case CMD_BIAS_CAL: detector.reset(); detector.force=true; break;
      case CMD_LIFT_MODE: if (r.length==2) detector.relaxed=r.bytes[1]; break;
      case CMD_SLEEP: if (healthy && !streaming) pauseUntilMotion(); break;
      case CMD_BLINK:
        if (!mode) {
          digitalWrite(19,HIGH);
          blinkAt=now;
        }
        break;
    }
  }
  if (blinkAt && (now-blinkAt>350 || mode)) {
    digitalWrite(19,LOW);
    blinkAt=0;
  }
}

int16_t quantize(float v) { return (int16_t)lroundf(fmaxf(-32768,fminf(32767,v))); }

void sendFull() {
  if (packet.n<4) return;
  embed(packet,vibration.word);
  streamChar->setValue((uint8_t*)&packet,sizeof packet);
  streamChar->notify();
  packet.n=0;
  ++packet.seq;
}

void emitSample(int64_t stamp,const Reading &r) {
  const Vec3f a=r.a, w=r.w;
  if (!packet.n) {
    packet.t_ms=uint32_t((stamp+500)/1000)+offsetMs;
    packet.flags=(mode ? FL_LIFT : 0) | FL_STILL;
  }
  if (!detector.still()) packet.flags &= ~FL_STILL;
  if (bias.count) packet.flags |= FL_CALIB_OK;
  if (a.norm()<.3f*kG) packet.flags |= FL_FREEFALL;
  auto &s=packet.s[packet.n++];
  s={{quantize(r.q[0]*16384),quantize(r.q[1]*16384),quantize(r.q[2]*16384),quantize(r.q[3]*16384)},
     {quantize(a.x/(kG*.000488f)),quantize(a.y/(kG*.000488f)),quantize(a.z/(kG*.000488f))},
     {quantize(w.x/(kDeg*.07f)),quantize(w.y/(kDeg*.07f)),quantize(w.z/(kDeg*.07f))}};
  sendFull();
}

// The values before a hole are sent all the same. A packet always has four, so the places after them get an attitude of
// length 0: the app takes only attitudes of length 1 as measured. The other fields repeat the last value.
void closePacket(int64_t resumed) {
  Reading last;
  int64_t stamp;
  if (stream.pending(last,stamp)) emitSample(stamp,last);
  while (packet.n) {
    stream.skip();
    ImuSample &s=packet.s[packet.n];
    s=packet.s[packet.n-1];
    for (int16_t &q : s.q) q=0;
    ++packet.n;
    sendFull();
  }
  stream.resume(resumed);
  vibration.restart();
  detector.reset();
}

struct Bench { uint32_t reads=0, missed=0, holes=0, longest=0, work=0, busiest=0; } bench;

// For the bench: one line on the USB serial port (115200 baud) every 10 s, only while a cable is plugged in. It is
// shorter than the buffer of the port, so nothing waits for it.
void report(uint32_t now) {
  static uint32_t at=0;
  if (now-at<10000) return;
  at=now;
  if (capsule.usb())
    esp_rom_printf("ALTO %d.%d %c mhz=%u n=%u miss=%u hole=%u gap=%u work=%u/%u i2c=%u imu=%u heap=%u mv=%u\n",
      MOS_FW_MAJOR,MOS_FW_MINOR,MOS_SIDE ? 'R' : 'L',(unsigned)getCpuFrequencyMhz(),(unsigned)bench.reads,
      (unsigned)bench.missed,(unsigned)bench.holes,(unsigned)bench.longest,
      (unsigned)(bench.reads ? bench.work/bench.reads : 0),(unsigned)bench.busiest,(unsigned)watch.failures,
      (unsigned)watch.resets,(unsigned)ESP.getMinFreeHeap(),(unsigned)statusData.batt_mV);
  bench=Bench();
}

// An error is reported at once, not with the next regular status.
void setImuError(bool on) {
  if (on==bool(statusData.err & ERR_IMU)) return;
  statusData.err^=ERR_IMU;
  nextStatus=millis();
}

void repairIMU(uint32_t now) {
  if (repairAt && now-repairAt<5000) return;
  repairAt=now;
  ++watch.resets;
  Wire.end();
  healthy=configureIMU();
  watch.restart();
  interrupt();
}

void sample() {
  const int64_t t=esp_timer_get_time();
  const uint32_t now=t/1000;
  due=t+(idle ? kIdleTickUs : kTickUs);
  Vec3f a,raw;
  Reading r;
  const bool read=measure(a,raw,&r.railed);
  if (watch.broken()) { setImuError(true); repairIMU(now); return; }
  if (!read) return;
  if (watch.fine()) setImuError(false);

  const int64_t gap=lastReading ? t-lastReading : 0;
  lastReading=t;
  const bool hole=!idle && gap>kHoleUs;
  if (hole) {
    if (gap>kKeepUs && connected && streaming && !mode) closePacket(t);
    else interrupt();
  }
  if (!idle && gap) {
    const int missed=int((gap+kTickUs/2)/kTickUs)-1;
    ++bench.reads;
    if (missed>0) bench.missed+=missed;
    if (hole) ++bench.holes;
    if (gap>bench.longest) bench.longest=gap;
    if (load.add(now,missed>0) && streaming && getCpuFrequencyMhz()<160) setCpuFrequencyMhz(160);
  }

  const float dt=gap>0 && gap<=kIdleTickUs*2 ? gap*1e-6f : kTickUs*1e-6f;
  const bool forced=detector.force;
  if (detector.update(raw,a,temp,dt,bias)) {
    biasDirty=true;
    if (forced) savedAt=0;
  }
  const float g=a.norm()/kG;
  Vec3f w=raw-bias.at(temp);
  if (!idle) {
    attitude.add(t,w,a);
    vibration.add(g);
  }
  int next=power.update(now,fabsf(g-1),w.norm()/kDeg);
  if (next==2) {
    // Never while recording: a chairlift can be calm for longer than three minutes.
    if (!capsule.high && !(connected && streaming)) { pauseUntilMotion(); return; }
    next=1;
  }
  if (mode!=next) { packet.n=0; stream.restart(); mode=next; }
  if (idle || !connected || !streaming || (statusData.err & ERR_IMU)) return;
  r.a=a; r.w=raw;
  r.q[0]=attitude.filter.q0; r.q[1]=attitude.filter.q1; r.q[2]=attitude.filter.q2; r.q[3]=attitude.filter.q3;
  Reading out;
  int64_t stamp;
  if (stream.add(t,r,mode!=0,out,stamp)) emitSample(stamp,out);
}

void loop() {
  // One wait covers all ticks that went by. The limit keeps commands and the watchdog alive should the timer fail.
  ulTaskNotifyTake(pdTRUE,pdMS_TO_TICKS(idle || !healthy ? 50 : 5));
  const int64_t began=esp_timer_get_time();
  uint32_t now=began/1000;
  const bool rest=!connected && !advertise && now-alone>=30000;
  if (rest!=idle) {
    idle=rest;
    interrupt();
    attitude.restart();
    lastReading=0;
    pace(idle ? kIdleTickUs : kTickUs);
  }
  if (healthy) sample();
  else { due=INT64_MAX; repairIMU(now); }
  commands(now);
  if(!ticked || now-lastTick>=1000) {
    ticked=true; lastTick=now; battery();
    float die=temperatureRead();
    // Of the motion sensor: that is how the app labels the value of every firmware but 2.2, which sent the processor's.
    statusData.temp_C=healthy && temp>=-40 && temp<=100 ? lroundf(temp) : INT8_MIN;
    // never "resting", so it does not heat: that would cost battery and allows no use below 0 degrees
    capsule.tick(now,digitalRead(3),statusData.batt_mV,statusData.percent,die,temp,false);
    if (biasDirty && !streaming && (!savedAt || now-savedAt>600000)) saveBias(now);
  }
  paint(now);
  if ((int32_t)(now-nextStatus)>=0) {
    nextStatus=now+5000;
    statusData.state=detector.force ? ST_BIAS_CAL : streaming ? ST_STREAMING : ST_IDLE;
    statusChar->setValue((uint8_t*)&statusData,sizeof statusData);
    if (connected) statusChar->notify();
  }
  report(now);
  if (!idle) {
    const uint32_t work=esp_timer_get_time()-began;
    bench.work+=work;
    if (work>bench.busiest) bench.busiest=work;
  }
}
