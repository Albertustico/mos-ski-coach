// One scenario with one sketch: SKETCH is the path of the .ino. Output: one line of figures per run, optionally the packets.
#include "fake.h"
#include "gatt.h"
World W; ESPClass ESP; TwoWire Wire; BLEServer theServer; BLEAdvertising theAdv; std::map<int, BLECharacteristic*> theChars;
#include SKETCH

using V = std::vector<uint8_t>;
static uint32_t rnd = 1;
static double uniform() { rnd = rnd * 1664525u + 1013904223u; return rnd / 4294967296.0; }
static double gauss(double s) { double x = 0; for (int i = 0; i < 12; i++) x += uniform(); return s * (x - 6); }
static const double D = M_PI / 180, G9 = 9.81;

static void send(int id, V v) {
  auto c = theChars[id]; c->v.assign(v.begin(), v.end()); if (c->cb) c->cb->onWrite(c);
}
static uint32_t phoneMs() { return (uint32_t)(int64_t)((W.t - W.start) / 1000 + 5000000); }
static void sync() { uint32_t p = phoneMs(); V v{3, 0, 0, 0, 0}; memcpy(&v[1], &p, 4); send(2, v); }
static void link() {
  W.linked = true; esp_ble_gatts_cb_param_t p{}; theServer.cb->onConnect(&theServer); theServer.cb->onConnect(&theServer, &p);
}
static void unlink() { W.linked = false; theServer.cb->onDisconnect(&theServer); }
static void at(double s, std::function<void()> f) { W.events.push_back({W.start + (int64_t)(s * 1e6), f}); }

// Rolling left and right with known angle; the acceleration is gravity plus optional vibration across.
struct Roll { double deg, hz, shake = 0, shakeHz = 90, load = 0; };
static Truth roll(Roll r, double s) {
  const double p = 2 * M_PI * r.hz, x = r.deg * D * std::sin(p * s), w = r.deg * D * p * std::cos(p * s);
  const double v = r.shake * G9 * std::sin(2 * M_PI * r.shakeHz * s);
  return {{0, G9 * std::sin(x), G9 * std::cos(x) + v + r.load * G9 * std::fabs(std::sin(p * s))}, {w, 0, 0}};
}
static double med(std::vector<double> v) { if (v.empty()) return NAN; std::sort(v.begin(), v.end()); return v[v.size() / 2]; }

int main(int argc, char** argv) {
  const std::string what = argc > 1 ? argv[1] : "ride";
  double seconds = 60;
  bool record = true;
  Roll r{40, 0.5, 0, 90, 0.5};
  int64_t from = 3000000;
  std::function<Truth(double)> still = [](double) { return Truth{{0, 0, G9}, {0, 0, 0}}; };
  W.noise = [](double s) { return gauss(s); };
  W.motion = [&](double s) { return s < 3 ? still(s) : roll(r, s - 3); };
  double yaw = 0, gapAt = 0;
  if (what == "ride") {}
  else if (what == "stalls") for (int i = 0; i < 40; i++) W.stalls.push_back({0, (int64_t[]){4000, 6000, 9000, 14000, 45000}[i % 5]});
  else if (what == "yaw") {                                   // 90 degrees in one second, `argv[2]` us missing in it
    yaw = 90; gapAt = 10.4; seconds = 14;
    W.motion = [&](double s) { return Truth{{0, 0, G9}, {0, 0, s > 10 && s <= 11 ? 90 * D : 0}}; };
    W.stalls.push_back({0, atoll(argv[2])});
  }
  else if (what == "shake") { r = {0, 1, 2, atof(argv[2]), 0}; seconds = 30; }
  else if (what == "lift") { W.motion = still; seconds = 600; }
  else if (what == "table") { W.motion = still; seconds = 600; record = false; }
  else if (what == "alone") { seconds = 600; record = false; }
  else if (what == "gentle") { seconds = 120; W.motion = [](double s) { double w = 30 * D * std::sin(2 * M_PI * s / 8); return Truth{{0, .08 * G9, G9}, {0, 0, w}}; }; }
  else if (what == "frozen") { W.frozen = [](double s) { return s > 20 && !(W.resets > 1); }; }
  else if (what == "deaf") { W.readFails = [](double s) { return s > 20 && !(W.resets > 1); }; }
  else if (what == "timeout") { W.failUs = 50000; W.readFails = [](double s) { return s > 20 && !(W.resets > 1); }; }  // the default of Wire
  else if (what == "stale") {                                 // a command that arrives together with the end of its connection
    W.start = from; record = false; static const uint8_t command = atoi(argv[2]);
    at(1, link); at(20, [] { send(2, {command}); unlink(); }); at(24, link); at(24.5, sync);
  }
  else if (what == "noflash") {                               // one short rest, the first attempt to store each value fails
    W.start = from; record = false; seconds = 640; W.flashFails = 2;
    W.motion = [&](double s) { return s > 2 && s < atof(argv[2]) ? still(s) : roll(r, s); };
    static V mount(40, 1); at(1, link); at(20, [] { send(4, mount); }); at(25, [] { send(4, mount); });
  }
  else if (what == "late") { W.imuPresent = false; at(10, [] { W.imuPresent = true; }); }
  else if (what == "adc") { static int n = 0; W.adc = [] { return ++n % 8 == 3 ? 0 : 1950; }; }
  else if (what == "wrap32") from = 4294967296LL - 30000000;       // micros() starts again
  else if (what == "wrapms") from = 4294967296LL * 1000 - 30000000; // millis() starts again
  else if (what == "badbias") { mos::BiasModel b; b.count = b.next = 1; b.b0.x = NAN; W.flash["bias"].assign((uint8_t*)&b, (uint8_t*)&b + sizeof b); }
  else if (what == "drop") { seconds = 90; }
  else if (what == "fresh") {                                 // no offset stored, moving until 25 s, then standing: the app allows learning
    W.motion = [&](double s) { return s < 25 ? roll(r, s) : still(s); };
    at(4.7, [] { send(2, {8, 1}); });
  }
  else if (what == "drift") {                                 // the offset moves by argv[2] deg/s from 20 to 60 s, standing until 120 s, then riding
    seconds = 180; const double d = atof(argv[2]) * D;
    W.motion = [&, d](double s) { Truth m = s < 120 ? still(s) : roll(r, s - 120); m.w[0] += d * std::min(1.0, std::max(0.0, (s - 20) / 40)); return m; };
    at(21, [] { send(2, {8, 1}); }); at(123, [] { send(2, {8, 0}); });
  }
  else if (what == "hole") for (int i = 0; i < 30; i++) W.stalls.push_back({0, atoll(argv[2])});
  else if (what == "long") { seconds = 4 * 3600; W.motion = [&](double s) { return roll({std::fmod(s, 600) < 300 ? 40.0 : 0.0, 0.5, 0, 90, std::fmod(s, 600) < 300 ? 0.5 : 0.0}, s); }; }
  else { fprintf(stderr, "unknown scenario\n"); return 2; }

  W.start = W.t = W.panelSince = from; W.end = from + (int64_t)(seconds * 1e6);
  if (what == "stalls") for (size_t i = 0; i < W.stalls.size(); i++) W.stalls[i].first = from + (int64_t)((6 + i * 1.3) * 1e6);
  if (what == "hole") for (size_t i = 0; i < W.stalls.size(); i++) W.stalls[i].first = from + (int64_t)((6 + i * 1.713) * 1e6);
  if (what == "yaw") W.stalls[0].first = from + (int64_t)(gapAt * 1e6);
  if (record || what == "table") at(1, link);
  if (record) { at(1.5, sync); at(1.6, [] { send(2, {1}); }); for (double s = 31.5; s < seconds; s += 30) at(s, sync); }
  if (what == "drop") { at(40, unlink); at(44, link); at(44.5, sync); at(44.6, [] { send(2, {1}); }); }
  std::stable_sort(W.events.begin(), W.events.end(), [](auto& a, auto& b) { return a.first < b.first; });

  std::string ended = "running";
  const auto t0 = W.t;
  int64_t turn = 0;                                         // longest turn of the loop, the watchdog allows 5 s
  try { setup(); for (;;) { const int64_t b = W.t; loop(); turn = std::max(turn, W.t - b); if (W.busy == 0) W.run(1, true); } }
  catch (Finished&) {}
  catch (Slept& s) { ended = "asleep at " + std::to_string((int)((s.at - W.start) / 1000000)) + " s"; }
  catch (Restart&) { ended = "restarted"; }
  if (!W.panelAsleep) W.panelOn += W.t - W.panelSince;

  // What the app would read: the first time stamp and three more at the nominal distance.
  std::vector<double> label, angle, ax; int fast = 0, slow = 0, jumps = 0, inside = 0; double lastT = -1, worst = 0, longest = 0; long lastSeq = -1;
  double known = NAN, hole = 0; int over = 0;               // offset known from, longest distance of two samples, how often above the limit of the app
  double yawEnd = 0, yawStart = 1e9;
  for (auto& p : W.packets) {

    ImuPacket k; memcpy(&k, p.data.data(), sizeof k);
    const bool low = k.flags & 8; (low ? slow : fast)++;
    const double t = (double)(int32_t)(k.t_ms - 5000000u) / 1000, dt = low ? .1 : 1 / 104.0;
    if (lastSeq >= 0 && lastT >= 0) { double step = t - lastT - 4 * dt * (uint16_t)(k.seq - lastSeq); if (std::fabs(step) > .005) ++jumps; longest = std::max(longest, t - lastT); }
    if (std::isnan(known) && k.flags & FL_CALIB_OK) known = t;
    if (lastT >= 0 && !low) { const double h = t - lastT - 3 * dt; hole = std::max(hole, h); over += h > .075; }
    lastSeq = k.seq; lastT = t;
    if (low || t < 6) continue;
    for (int i = 0; i < 4; i++) {
      const double s = t + i * dt; auto& m = k.s[i];
      const double q0 = m.q[0] / 16384., q1 = m.q[1] / 16384., q3 = m.q[3] / 16384.;
      ax.push_back(m.a[2] * .488e-3);
      if (what == "drift" && s > 125) angle.push_back(std::fabs(2 * std::atan2(q1, q0) / D - r.deg * std::sin(2 * M_PI * r.hz * (s - 120))));
      if (what == "yaw") { double y = 2 * std::atan2(q3, q0) / D; if (s < 9.9) yawStart = y; if (s > 11.5) yawEnd = y; continue; }
      if (what != "ride" && what != "stalls" && what != "wrap32" && what != "wrapms" && what != "badbias") continue;
      // the rate says at which moment the reading was taken
      const double pw = 2 * M_PI * r.hz, amp = r.deg * D * pw, w = m.g[0] * .07 * D, c = amp * std::cos(pw * (s - 3)), d = -amp * pw * std::sin(pw * (s - 3));
      if (std::fabs(d) > .8 * amp * pw) { double e = (w - c) / d * 1000; label.push_back(e); if (std::fabs(e) > 7) ++inside; worst = std::max(worst, std::fabs(e)); }
      const double x = 2 * std::atan2(q1, q0) / D; angle.push_back(std::fabs(x - r.deg * std::sin(pw * (s - 3))));
    }
  }

  double lab = med(label); std::vector<double> spread; for (double e : label) spread.push_back(std::fabs(e - lab));
  std::sort(spread.begin(), spread.end()); std::sort(angle.begin(), angle.end());
  double mean = 0, var = 0; for (double v : ax) mean += v / ax.size(); for (double v : ax) var += (v - mean) * (v - mean) / ax.size();
  auto p99 = [](std::vector<double>& v) { return v.empty() ? NAN : v[(size_t)(v.size() * .99)]; };
  const double span = (W.t - t0) * 1e-6;
  printf("%-8s %-16s mhz=%d busy=%.1f%% reads/s=%.1f fast=%d slow=%d jumps=%d gapmax=%.0fms label=%.2f+-%.2fms angle99=%.2f yaw=%.2f az_rms=%.3fg "
         "panel=%.0f%% status=%zu adv=%d supervision=%d flash=%ld resets=%ld mv=%d..%d err=%d..%d bias=%d temp=%d known=%.1f hole=%.1f over75=%d loop=%.0fms kept=%zu\n",
         what.c_str(), ended.c_str(), W.mhz, 100 * W.busy / (span * 1e6), W.reads / span, fast, slow, jumps, longest * 1000, lab, p99(spread), p99(angle),
         yaw ? yawEnd - yawStart : NAN, std::sqrt(var), 100 * W.panelOn / (span * 1e6), W.statuses.size(), W.advInterval, W.timeoutMs, W.flashWrites, W.resets,
         [] { int m = 9999; for (auto& s : W.statuses) { StatusPacket p; memcpy(&p, s.data.data(), 9); m = std::min<int>(m, p.batt_mV); } return m; }(),
         [] { int m = 0; for (auto& s : W.statuses) { StatusPacket p; memcpy(&p, s.data.data(), 9); m = std::max<int>(m, p.batt_mV); } return m; }(),
         [] { int m = 255; for (auto& s : W.statuses) { StatusPacket p; memcpy(&p, s.data.data(), 9); m = std::min<int>(m, p.err); } return m; }(),
         [] { int m = 0; for (auto& s : W.statuses) { StatusPacket p; memcpy(&p, s.data.data(), 9); m = std::max<int>(m, p.err); } return m; }(), bias.valid() ? bias.count : -1,
         [] { StatusPacket p{}; if (!W.statuses.empty()) memcpy(&p, W.statuses.back().data.data(), 9); return (int)p.temp_C; }(), known, hole * 1000, over, turn / 1000., W.flash.size());
  if (getenv("LOG")) printf("%s", W.log.c_str());
  if (const char* f = getenv("DUMP")) {   // arrival in us, length, bytes; 0x80 in the length marks a status
    FILE* o = fopen(f, "wb");
    size_t i = 0, j = 0;
    auto put = [&](World::Sent& s, int mark) { int64_t t = s.at - W.start + 20000; uint8_t n = (uint8_t)(s.data.size() | mark); fwrite(&t, 8, 1, o); fwrite(&n, 1, 1, o); fwrite(s.data.data(), 1, s.data.size(), o); };
    while (i < W.packets.size() || j < W.statuses.size())
      if (j >= W.statuses.size() || (i < W.packets.size() && W.packets[i].at <= W.statuses[j].at)) put(W.packets[i++], 0); else put(W.statuses[j++], 128);
    fclose(o);
  }
}
