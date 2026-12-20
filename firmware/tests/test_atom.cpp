#include <cassert>
#include "power.h"
#include "gatt.h"
int main() {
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
