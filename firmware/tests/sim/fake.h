// Stand-ins for the ESP32 libraries. The unchanged sketch runs on a clock that only moves when the sketch waits, reads the
// sensor or calculates. Times for calculating are assumptions, see README.md. Nothing here says anything about current.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <vector>
using std::isfinite;
#define OUTPUT 1
#define INPUT 0
#define INPUT_PULLDOWN 2
#define HIGH 1
#define LOW 0
#define TFT_BLACK 0
#define constrain(x, a, b) ((x) < (a) ? (a) : (x) > (b) ? (b) : (x))

struct Truth { double a[3], w[3]; };          // m/s^2 and rad/s in sensor axes
struct Restart {};                            // ESP.restart()
struct Finished {};
struct Slept { int64_t at; };

struct World {
  int64_t t = 0, end = 0, start = 0;          // us
  int64_t busy = 0;                           // us in which the reading core was not waiting
  int mhz = 240;
  std::function<Truth(double)> motion;        // seconds since start
  std::function<double(double)> noise = [](double) { return 0.0; };
  std::function<bool(double)> readFails = [](double) { return false; };
  std::function<bool(double)> frozen = [](double) { return false; };
  int64_t failUs = 0;                         // how long a failed reading keeps the bus waiting
  int flashFails = 0;                         // so many writes to the flash fail
  std::function<int()> adc = [] { return 1950; };
  std::vector<std::pair<int64_t, int64_t>> stalls;   // time, length: the core is taken away
  std::vector<std::pair<int64_t, std::function<void()>>> events;
  size_t nextStall = 0, nextEvent = 0;
  bool usb = false, linked = false, imuPresent = true;
  uint8_t reg[256] = {}, held[14] = {};
  long reads = 0, resets = 0, flashWrites = 0, lightSleeps = 0;
  bool panelAsleep = false; int64_t panelSince = 0, panelOn = 0;
  int advInterval = 0; long advStarts = 0; int timeoutMs = 0;
  int loopWDT = 0;
  std::map<std::string, std::vector<uint8_t>> flash;
  struct Sent { int64_t at; std::vector<uint8_t> data; };
  std::vector<Sent> packets, statuses;
  int64_t tickPeriod = 0, tickNext = 0; int pending = 0;
  std::string log;

  double s() const { return (t - start) * 1e-6; }
  void run(int64_t us, bool working) {
    const int64_t to = t + us;
    if (working) busy += us;
    t = to;
    while (nextStall < stalls.size() && stalls[nextStall].first <= t) t += stalls[nextStall++].second;
    while (tickPeriod && tickNext <= t) { ++pending; tickNext += tickPeriod; }
    while (nextEvent < events.size() && events[nextEvent].first <= t) events[nextEvent++].second();
    if (t >= end) throw Finished();
  }
  void work(double usAt240) { run((int64_t)std::llround(usAt240 * 240 / mhz), true); }
};
extern World W;

// --- Arduino core
class Print {}; class Stream {}; class String {}; class Client {}; class Server {}; class IPAddress {};  // names that a sketch cannot use
inline uint32_t millis() { return (uint32_t)(W.t / 1000); }
inline uint32_t micros() { W.run(1, true); return (uint32_t)W.t; }
inline int64_t esp_timer_get_time() { return W.t; }
inline void delay(uint32_t ms) { W.run(ms * 1000 - W.t % 1000, false); }  // ends on a system tick
inline void pinMode(int, int) {}
inline void digitalWrite(int, int) {}
inline int digitalRead(int pin) { return pin == 3 ? W.usb : pin == 35; }
inline uint32_t analogReadMilliVolts(int) { W.work(40); return W.adc(); }
inline float temperatureRead() { return 40; }
inline bool setCpuFrequencyMhz(uint32_t f) { W.mhz = f; return true; }
inline uint32_t getCpuFrequencyMhz() { return W.mhz; }
inline void enableLoopWDT() { W.loopWDT = 1; }
inline void disableLoopWDT() { W.loopWDT = 0; }
struct ESPClass { [[noreturn]] void restart() { throw Restart(); } uint32_t getMinFreeHeap() { return 150000; } };
extern ESPClass ESP;

// --- FreeRTOS, esp_timer, sleep
typedef void* TaskHandle_t;
inline TaskHandle_t xTaskGetCurrentTaskHandle() { return &W; }
inline void xTaskNotifyGive(TaskHandle_t) {}
#define pdTRUE 1
#define pdMS_TO_TICKS(x) (x)
inline uint32_t ulTaskNotifyTake(int, uint32_t ms) {
  const int64_t limit = W.t + ms * 1000;
  while (!W.pending && W.t < limit) {
    int64_t to = limit;
    if (W.tickPeriod) to = std::min(to, W.tickNext);
    W.run(std::max<int64_t>(to - W.t, 1), false);
  }
  int n = W.pending; W.pending = 0;
  return n;
}
struct Queue { size_t max, size; std::vector<std::vector<uint8_t>> items; };
typedef Queue* QueueHandle_t;
inline QueueHandle_t xQueueCreate(size_t n, size_t size) { return new Queue{n, size, {}}; }
inline int xQueueSend(QueueHandle_t q, const void* p, int) {
  if (q->items.size() >= q->max) return 0;
  q->items.emplace_back((const uint8_t*)p, (const uint8_t*)p + q->size);
  return 1;
}
inline int xQueueReceive(QueueHandle_t q, void* p, int) {
  if (q->items.empty()) return 0;
  memcpy(p, q->items[0].data(), q->size);
  q->items.erase(q->items.begin());
  return 1;
}
typedef int esp_err_t;
#define ESP_OK 0
struct esp_timer_create_args_t { void (*callback)(void*); void* arg; int dispatch_method; const char* name; bool skip_unhandled_events; };
typedef void* esp_timer_handle_t;
inline esp_err_t esp_timer_create(const esp_timer_create_args_t*, esp_timer_handle_t* h) { *h = &W; return 0; }
inline esp_err_t esp_timer_stop(esp_timer_handle_t) { W.tickPeriod = 0; W.pending = 0; return 0; }
inline esp_err_t esp_timer_start_periodic(esp_timer_handle_t, uint64_t us) { W.tickPeriod = us; W.tickNext = W.t + us; return 0; }
inline void esp_sleep_enable_timer_wakeup(uint64_t) {}
inline esp_err_t esp_light_sleep_start() { ++W.lightSleeps; throw Slept{W.t}; }
template <class... A> void esp_rom_printf(const char* f, A... a) { char b[300]; snprintf(b, sizeof b, f, a...); W.log += b; }

// --- motion sensor
struct TwoWire {
  uint8_t r = 0; std::vector<uint8_t> out; int n = 0;
  uint8_t data[14];
  void begin(int, int, int) {}
  void end() {}
  void beginTransmission(int) { n = 0; }
  void write(uint8_t v) {
    if (!n++) { r = v; return; }
    W.reg[r] = v;
    if (r == 0x6B && v & 0x80) ++W.resets;
  }
  int endTransmission(bool = true) { W.work(10); W.run(70, false); return W.imuPresent ? 0 : 2; }
  size_t requestFrom(uint8_t, size_t want) {
    W.run(25 * (want + 1), false);  // 400 kHz, 9 clocks a byte, and gaps; the driver waits for an interrupt
    if (!W.imuPresent || W.readFails(W.s())) { W.run(W.failUs, false); return 0; }
    if (r == 0x75) { data[0] = 0x19; return want; }
    if (!W.frozen(W.s())) {
      Truth m = W.motion(W.s());
      auto put = [&](int i, double v) {
        int q = (int)std::lround(std::max(-32768.0, std::min(32767.0, v)));
        W.held[i] = (uint8_t)(q >> 8); W.held[i + 1] = (uint8_t)q;
      };
      for (int k = 0; k < 3; k++) put(2 * k, m.a[k] / 9.81 * 2048 + W.noise(3));
      put(6, (22.0 - 25) * 326.8 + W.noise(2));
      for (int k = 0; k < 3; k++) put(8 + 2 * k, m.w[k] * 180 / M_PI * 16.4 + W.noise(1));
    }
    memcpy(data, W.held, 14);
    ++W.reads;
    return want;
  }
  size_t readBytes(uint8_t* b, size_t k) { memcpy(b, data, k); if (k == 14) W.work(100); return k; }  // assumed for filter and windows
};
extern TwoWire Wire;

// --- display
struct M5GFX {
  void init() {} void setRotation(int) {} void setBrightness(int) {} void fillScreen(int) {}
  int width() { return 135; } int height() { return 240; }
  uint16_t color565(int, int, int) { return 1; }
  void fillRect(int, int, int, int, int) { W.run(450, true); }
  void sleep() { if (!W.panelAsleep) W.panelOn += W.t - W.panelSince; W.panelAsleep = true; W.panelSince = W.t; }
  void wakeup() { W.panelAsleep = false; W.panelSince = W.t; }
};

// --- flash
struct Preferences {
  bool begin(const char*) { return true; }
  size_t getBytesLength(const char* k) { return W.flash.count(k) ? W.flash[k].size() : 0; }
  size_t getBytes(const char* k, void* p, size_t n) { memcpy(p, W.flash[k].data(), n); return n; }
  size_t putBytes(const char* k, const void* p, size_t n) {
    ++W.flashWrites; W.run(20000, true);  // assumed: a page may have to be erased first
    if (W.flashFails > 0) { --W.flashFails; return 0; }
    W.flash[k].assign((const uint8_t*)p, (const uint8_t*)p + n); return n;
  }
};

// --- Bluetooth
typedef uint8_t esp_bd_addr_t[6];
struct esp_ble_gatts_cb_param_t { struct { esp_bd_addr_t remote_bda; } connect; };
struct BLEUUID { BLEUUID(uint8_t* p, size_t, bool) : id(p[12]) {} int id; };
struct BLE2902 {};
struct BLECharacteristic;
struct BLECharacteristicCallbacks { virtual void onWrite(BLECharacteristic*) {} };
struct BLECharacteristic {
  enum { PROPERTY_NOTIFY = 1, PROPERTY_READ = 2, PROPERTY_WRITE = 4, PROPERTY_WRITE_NR = 8 };
  int id; std::string v; BLECharacteristicCallbacks* cb = nullptr;
  void addDescriptor(BLE2902*) {}
  void setCallbacks(BLECharacteristicCallbacks* c) { cb = c; }
  std::string getValue() { return v; }
  void setValue(uint8_t* p, size_t n) { v.assign((char*)p, n); }
  void notify() {
    W.work(120);
    if (!W.linked) return;
    std::vector<uint8_t> d(v.begin(), v.end());
    (id == 1 ? W.packets : W.statuses).push_back({W.t, d});
  }
};
struct BLEService {
  BLECharacteristic* createCharacteristic(BLEUUID u, int);
  void start() {} BLEUUID getUUID() { static uint8_t z[16]; return BLEUUID(z, 16, false); }
};
struct BLEServer;
struct BLEServerCallbacks {
  virtual void onConnect(BLEServer*) {} virtual void onConnect(BLEServer*, esp_ble_gatts_cb_param_t*) {}
  virtual void onDisconnect(BLEServer*) {}
};
struct BLEServer {
  BLEServerCallbacks* cb = nullptr;
  void setCallbacks(BLEServerCallbacks* c) { cb = c; }
  BLEService* createService(BLEUUID) { return new BLEService; }
  void updateConnParams(esp_bd_addr_t, uint16_t, uint16_t, uint16_t, uint16_t timeout) { W.timeoutMs = timeout * 10; }
};
struct BLEAdvertising {
  int lo = 32;
  void addServiceUUID(BLEUUID) {} void setScanResponse(bool) {}
  void setMinInterval(int v) { lo = v; } void setMaxInterval(int) {}
  void start() { W.advInterval = lo; ++W.advStarts; } void stop() {}
};
extern BLEServer theServer; extern BLEAdvertising theAdv; extern std::map<int, BLECharacteristic*> theChars;
inline BLECharacteristic* BLEService::createCharacteristic(BLEUUID u, int) { auto c = new BLECharacteristic; c->id = u.id; theChars[u.id] = c; return c; }
struct BLEDevice {
  static void init(const char*) {} static void setMTU(int) {} static void deinit(bool) {}
  static BLEServer* createServer() { return &theServer; }
  static BLEAdvertising* getAdvertising() { return &theAdv; }
  static void startAdvertising() { theAdv.start(); }
};
