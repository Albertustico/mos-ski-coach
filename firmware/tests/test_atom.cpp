#include <cassert>
#include "power.h"
#include "capsule.h"
#include "gatt.h"
int main() {
  Capsule c{};
  c.tick(0,false,3700,25,3,2,true); assert(!c.warming);
  c.tick(1000,false,3700,45,3,2,false); assert(!c.warming);
  c.tick(2000,false,3700,45,3,2,true); assert(c.warming);
  c.tick(3000,false,3700,45,6,2,true); assert(c.warming);
  c.tick(22000,false,3700,45,3,2,true); assert(!c.warming && c.lockout);
  c.tick(62000,false,3700,45,NAN,2,true); assert(!c.warming);
  c.tick(63000,false,3700,45,3,2,true); assert(c.warming);
  c.tick(64000,false,3700,45,7,3,true); assert(!c.warming);
  assert(c.light(5001,false,true,3700)==Capsule::syncBlue);
  assert(c.light(5001,true,true,3700)==Capsule::dark);
  assert(c.light(5200,false,true,3700)==Capsule::dark);
  for(int i=0;i<3;i++) c.tick(65000+i*1000,true,3800,55,3,2,true);
  assert(c.light(0,false,true,3800)==Capsule::amber && !c.warming);
  for(int i=0;i<30;i++) c.tick(68000+i*1000,true,4200,100,3,2,true);
  assert(c.light(0,false,true,4200)==Capsule::fullWhite);
  c.tick(99000,false,4200,100,20,20,true);
  assert(!c.usb() && !c.full);
  Power p{};
  assert(p.update(12000,0,0)==0);
  assert(p.update(12001,0,0)==1);
  assert(p.update(180001,0,0)==2);
  assert(p.update(180002,.15f,0)==0);
  assert(p.update(400000,0,4)==1);
  Vibration v;
  for(int i=0;i<100;i++) v.add(1);
  assert(!v.word);
  for(int i=0;i<100;i++) v.add(1+.4f*sinf(i*1.5707963f));
  assert((v.word >> 8)>=190 && (v.word & 255)>30);
  ImuPacket packet{};
  embed(packet,0x9835);
  for(int i=0;i<16;++i) assert((packet.s[i/4].q[i%4]&1)==((0x9835>>i)&1));
}
