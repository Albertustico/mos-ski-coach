#pragma once
#include <stdint.h>
#include <math.h>

// GPIO3 sees the idle UART level of the VBUS-powered CH9102F.
// This is an indication only: TP4057 CHRG/STDBY are not routed to the ESP.
struct Capsule {
  enum Light { dark, syncBlue, amber, fullWhite };
  uint8_t high=0, fullTicks=0;
  bool warming=false, lockout=false, full=false;
  uint32_t changed=0;
  bool usb() const { return high>=3; }
  // One tick per second. No inferred charge without a valid pack voltage.
  void tick(uint32_t now, bool rxHigh, int mv, int percent, float die, float imu, bool resting) {
    high=rxHigh ? (high<3 ? high+1 : 3) : 0;
    bool valid=mv>=3000 && mv<=4300;
    if(!usb() || !valid || mv<4150) { fullTicks=0; full=false; }
    else if(percent==100 && ++fullTicks>=30) { fullTicks=30; full=true; }
    else if(!full && percent<100) fullTicks=0;
    if(lockout && now-changed>=40000) lockout=false;
    bool safe=resting && !rxHigh && valid && percent>25 &&
              isfinite(die) && die>=-25 && die<7 && isfinite(imu) &&
              imu>=-25 && imu<10 && fabsf(die-imu)<15;
    if(warming && (!safe || now-changed>=20000)) {
      warming=false; lockout=true; changed=now;
    } else if(!warming && !lockout && safe && die<4) {
      warming=true; changed=now;
    }
  }
  Light light(uint32_t sinceSync, bool riding, bool linked, int mv) const {
    if(riding) return dark;
    if(usb() && mv>=3000 && mv<=4300) return full ? fullWhite : amber;
    return linked && sinceSync%5000<150 ? syncBlue : dark;
  }
};
