#include <Wire.h>
#include <M5GFX.h>
#include <BLEDevice.h>
#include <BLE2902.h>
#include <Preferences.h>
#include <esp_sleep.h>
#include <atomic>
#include "side_config.h"
#include "gatt.h"
#include "power.h"
#include "capsule.h"
using namespace mos;

M5GFX screen;
uint32_t shown, due;
bool lastBLE=false;
Capsule capsule;
uint32_t syncAt=0, lastTick=0, lastPaint=0;
bool ticked=false;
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
  if(!regRead(0x75,&id,1)||id!=0x19||!regWrite(0x6B,0x80)) return false;
  delay(100);
  // 1 kHz source, filtered before the 400 Hz host readout.
  return regWrite(0x6B,1)&&regWrite(0x6C,0)&&regWrite(0x19,0)&&
    regWrite(0x1A,1)&&regWrite(0x1B,0x18)&&regWrite(0x1C,0x18)&&regWrite(0x1D,1);
}
bool measure(Vec3f &a,Vec3f &w){
  uint8_t b[14];
  if(!regRead(0x3B,b,14)) return false;
  auto val=[&](int i){return (int16_t)(b[i]<<8|b[i+1]);};
  a=Vec3f(val(0),val(2),val(4))*(kG/2048);
  w=Vec3f(val(8),val(10),val(12))*(kDeg/16.4f);
  temp=25+val(6)/326.8f;
  return true;
}
void battery(){
  uint32_t sum=0;
  for(int i=0;i<8;i++) sum+=analogReadMilliVolts(38);
  statusData.batt_mV=sum/4; // 2:1 divider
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
    bool riding=streaming && mode==0 && !detector.still();
    auto light=capsule.light(now-syncAt,riding,linked,statusData.batt_mV);
    if(blinkAt && !riding) light=Capsule::syncBlue;
    level=capsule.warming && mode && !riding ? 6 : 0;
    if(light==Capsule::amber) level=30+abs(100-int(now%2400)/12);
    if(light==Capsule::syncBlue) level=128;
    if(light==Capsule::fullWhite) level=70;
    if(target!=light) { target=light; row=0; }
  }
  int output=row==224 ? level : 0;
  if(output!=brightness) { screen.setBrightness(output); brightness=output; }
  if(row==224 || (!level && target==Capsule::dark) ||
     (healthy && int32_t(due-micros())<700)) return;
  uint16_t color=target==Capsule::amber ? screen.color565(255,123,12) :
    target==Capsule::syncBlue ? screen.color565(56,189,248) :
    target==Capsule::fullWhite ? screen.color565(201,239,255) : TFT_BLACK;
  screen.fillRect(screen.width()/2-32,screen.height()/2-112+row,64,16,color);
  row+=16;
}
void setup() {
  pinMode(4,OUTPUT); digitalWrite(4,HIGH);
  pinMode(19,OUTPUT); digitalWrite(19,LOW);
  pinMode(35,INPUT);
  pinMode(3,INPUT_PULLDOWN);
  screen.init(); screen.setRotation(0); screen.setBrightness(0);
  screen.fillScreen(TFT_BLACK);
  statusData.temp_C=INT8_MIN;
  battery();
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
  shown=millis(); due=micros();
  power.reset(shown);
}

void pauseUntilMotion(){
  Vec3f initial,w,current;
  if(!measure(initial,w)) return;
  screen.setBrightness(0); screen.sleep();
  BLEDevice::deinit(false);
  regWrite(0x6C,7);
  esp_sleep_enable_timer_wakeup(80000);
  while(esp_light_sleep_start()==ESP_OK && digitalRead(35) && measure(current,w)
        && !digitalRead(3) && (current-initial).norm()<.035f*kG) {}
  ESP.restart();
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
  if(!ticked || now-lastTick>=1000) {
    ticked=true; lastTick=now; battery();
    float die=temperatureRead();
    statusData.temp_C=isfinite(die) && die>=-30 && die<=100 ? lroundf(die) : INT8_MIN;
    capsule.tick(now,digitalRead(3),statusData.batt_mV,statusData.percent,die,temp,
      healthy && !(statusData.err & ERR_IMU) && mode && now-power.moving>=12000);
  }
  paint(now);
  if ((int32_t)(now-nextStatus)>=0) {
    nextStatus=now+5000;

    statusData.state=detector.force ? ST_BIAS_CAL : streaming ? ST_STREAMING : ST_IDLE;
    statusChar->setValue((uint8_t*)&statusData,sizeof statusData);
    if (connected) statusChar->notify();
  }
  if (!healthy) { delay(5); return; }
  int32_t late=micros()-due;
  if(late<0) {
    // Use only idle time, capped to 600 us per 2.5 ms IMU frame.
    if(capsule.warming && mode && late < -1850) {
      uint32_t start=micros();
      while(micros()-start<600) { asm volatile("nop"); }
    }
    if(late<-1100) delay(1);
    return;
  }
  due+=2500;
  if(late>=2500) due=micros()+2500;
  Vec3f a,raw;
  if(!measure(a,raw)){statusData.err|=ERR_IMU; return;}
  statusData.err&=~ERR_IMU;
  bool forced=detector.force;
  if (detector.update(raw,a,temp,.0025f,bias) && (forced || !savedAt || now-savedAt>600000)) {
    if (prefs.putBytes("bias",&bias,sizeof bias)!=sizeof bias) statusData.err |= ERR_FLASH;
    savedAt=now;
  }
  Vec3f w=raw-bias.at(temp);
  fusion.update(w,a,.0025f);
  vibration.add(a.norm()/kG);
  int next=power.update(now,fabsf(a.norm()/kG-1),w.norm()/kDeg);
  if (next==2) {
    if(!capsule.high && !capsule.warming && !capsule.lockout) { pauseUntilMotion(); return; }
    next=1;
  }
  if (mode!=next) { packet.n=phase=0; mode=next; }
  phase+=mode ? 10 : 104;
  if (phase>=400) {
    phase-=400;
    if (connected && streaming) emitSample(now,a,raw);
  }
}
