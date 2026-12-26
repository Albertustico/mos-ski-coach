// Firmware of the ALTO boot sensor A1: motion sensor -> attitude -> packets, in the format of firmware 2.x, so the app needs no change.
// Never run on a board. Built for the board and for a simulated one (tests/radio).
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/uuid.h>
#include <zephyr/drivers/flash.h>
#include <zephyr/kernel.h>
#include <zephyr/kvss/nvs.h>
#include <zephyr/storage/flash_map.h>
#include "lsm6dsox.h"
#include "outbox.h"
#include "plan.h"
#include "diagnosis.h"
#ifdef CONFIG_BOARD_ALTO_A1
#include "board.h"
#else
#include "board_sim.h"
#endif
using namespace a1;

// The major number has to be 2, the app refuses any other. 2.2 and 2.3 are the M5.
constexpr uint8_t kMajor = 2, kMinor = 10;

namespace {

Board board;
Core core;
Sensor<Board> sensor(board);
Outbox outbox;
Plan plan;
Cell cell;
StatusPacket status = {0, kMajor, kMinor, INT8_MIN, 0, ST_IDLE, 0, 0};
CalibPacket mount = {{1, 0, 0, 0, 1, 0, 0, 0, 1}, 0};
bool mountKept = true;

K_SEM_DEFINE(work, 0, 1);
void wake() { k_sem_give(&work); }

// ---- from the Bluetooth thread to the loop
struct Request { uint8_t bytes[40]; uint8_t length; uint32_t atMs, link; };
K_MSGQ_DEFINE(requests, sizeof(Request), 12, 4);
K_MUTEX_DEFINE(guard);                                   // status and mount are read by the Bluetooth thread
bt_conn* phone = nullptr;                                // the loop takes a reference of its own, see `Link`
atomic_t links, sent, ended, stateSent;

class Link {
 public:
  Link() { k_mutex_lock(&guard, K_FOREVER); conn = phone ? bt_conn_ref(phone) : nullptr; k_mutex_unlock(&guard); }
  ~Link() { if (conn) bt_conn_unref(conn); }
  Link(const Link&) = delete;
  bt_conn* conn;
};

uint32_t nowMs() { return uint32_t(Board::micros() / 1000); }

void onConnected(bt_conn* c, uint8_t err) {
  if (err) return;
  k_mutex_lock(&guard, K_FOREVER);
  phone = bt_conn_ref(c);
  k_mutex_unlock(&guard);
  atomic_inc(&links);
  wake();
}
void onDisconnected(bt_conn* c, uint8_t) {
  k_mutex_lock(&guard, K_FOREVER);
  if (phone) bt_conn_unref(phone);
  phone = nullptr;
  k_mutex_unlock(&guard);
  atomic_inc(&ended);
  wake();
}
BT_CONN_CB_DEFINE(callbacks) = {.connected = onConnected, .disconnected = onDisconnected, .recycled = wake};

ssize_t onWrite(bt_conn*, const bt_gatt_attr* attr, const void* data, uint16_t n, uint16_t offset, uint8_t) {
  Request r = {};
  r.atMs = nowMs();                                      // the time sync counts from its arrival
  r.link = uint32_t(atomic_get(&links));
  const bool mounting = attr->user_data;
  if (offset) return BT_GATT_ERR(BT_ATT_ERR_INVALID_OFFSET);
  if (!n || (mounting ? n != sizeof mount : n > 5)) return BT_GATT_ERR(BT_ATT_ERR_INVALID_ATTRIBUTE_LEN);
  memcpy(r.bytes, data, n);
  r.length = uint8_t(n);
  if (mounting) {                                        // the app reads it back at once
    k_mutex_lock(&guard, K_FOREVER);
    mountKept = false;                                   // also the same again: storing it may have failed
    memcpy(&mount, data, n);
    k_mutex_unlock(&guard);
  } else if (k_msgq_put(&requests, &r, K_NO_WAIT)) return BT_GATT_ERR(BT_ATT_ERR_INSUFFICIENT_RESOURCES);
  wake();
  return n;
}
ssize_t onStatus(bt_conn* c, const bt_gatt_attr* a, void* to, uint16_t n, uint16_t offset) {
  k_mutex_lock(&guard, K_FOREVER); const StatusPacket s = status; k_mutex_unlock(&guard);
  return bt_gatt_attr_read(c, a, to, n, offset, &s, sizeof s);
}
ssize_t onMount(bt_conn* c, const bt_gatt_attr* a, void* to, uint16_t n, uint16_t offset) {
  k_mutex_lock(&guard, K_FOREVER); const CalibPacket m = mount; k_mutex_unlock(&guard);
  return bt_gatt_attr_read(c, a, to, n, offset, &m, sizeof m);
}
uint16_t low(uint32_t v) { return v > 0xFFFF ? 0xFFFF : uint16_t(v); }
ssize_t onDiagnosis(bt_conn* c, const bt_gatt_attr* a, void* to, uint16_t n, uint16_t offset) {
  const Trouble& t = sensor.trouble;                     // counters, each read whole
  const Diagnosis d = {1, uint8_t(plan.mode), sensor.id, board.cause(), low(t.bus), low(t.overruns), low(t.uncounted), low(t.stalls),
                       low(t.settings), low(t.frozen), low(t.tags), low(outbox.dropped), uint16_t(sensor.clock.period() * 10 + .5),
                       low(uint32_t(sensor.longestPause / 1000)), nowMs() / 1000};
  return bt_gatt_attr_read(c, a, to, n, offset, &d, sizeof d);
}

const bt_uuid_128 kService = {{BT_UUID_TYPE_128}, MOS_UUID(0x00)}, kImu = {{BT_UUID_TYPE_128}, MOS_UUID(0x01)},
                  kControl = {{BT_UUID_TYPE_128}, MOS_UUID(0x02)}, kStatus = {{BT_UUID_TYPE_128}, MOS_UUID(0x03)},
                  kCalib = {{BT_UUID_TYPE_128}, MOS_UUID(0x04)}, kDiagnosis = {{BT_UUID_TYPE_128}, MOS_UUID(0x05)};
int isMount;
BT_GATT_SERVICE_DEFINE(service,
  BT_GATT_PRIMARY_SERVICE(&kService),
  BT_GATT_CHARACTERISTIC(&kImu.uuid, BT_GATT_CHRC_NOTIFY, BT_GATT_PERM_NONE, NULL, NULL, NULL),
  BT_GATT_CCC(NULL, BT_GATT_PERM_READ | BT_GATT_PERM_WRITE),
  BT_GATT_CHARACTERISTIC(&kStatus.uuid, BT_GATT_CHRC_READ | BT_GATT_CHRC_NOTIFY, BT_GATT_PERM_READ, onStatus, NULL, NULL),
  BT_GATT_CCC(NULL, BT_GATT_PERM_READ | BT_GATT_PERM_WRITE),
  BT_GATT_CHARACTERISTIC(&kControl.uuid, BT_GATT_CHRC_WRITE | BT_GATT_CHRC_WRITE_WITHOUT_RESP, BT_GATT_PERM_WRITE, NULL, onWrite, NULL),
  BT_GATT_CHARACTERISTIC(&kCalib.uuid, BT_GATT_CHRC_READ | BT_GATT_CHRC_WRITE, BT_GATT_PERM_READ | BT_GATT_PERM_WRITE, onMount, onWrite, &isMount),
  BT_GATT_CHARACTERISTIC(&kDiagnosis.uuid, BT_GATT_CHRC_READ, BT_GATT_PERM_READ, onDiagnosis, NULL, NULL));
constexpr int kImuAttr = 1, kStatusAttr = 4;

// ---- flash memory
nvs_fs store;
bool stored = false;
enum : uint16_t { kBiasId = 1, kMountId = 2 };
uint32_t savedAt = 0;
bool everSaved = false;

void load() {
  store.flash_device = PARTITION_DEVICE(storage_partition);
  store.offset = PARTITION_OFFSET(storage_partition);
  flash_pages_info page;
  if (!flash_get_page_info_by_offs(store.flash_device, store.offset, &page)) {
    store.sector_size = uint16_t(page.size);
    store.sector_count = 4;
    stored = !nvs_mount(&store);
  }
  if (!stored) { status.err |= ERR_FLASH; return; }
  mos::BiasModel b;
  if (nvs_read(&store, kBiasId, &b, sizeof b) == sizeof b && b.valid()) core.bias = b;
  CalibPacket m;
  if (nvs_read(&store, kMountId, &m, sizeof m) == sizeof m) mount = m;
}
bool keep(uint16_t id, const void* data, size_t n) {
  const bool ok = stored && nvs_write(&store, id, data, n) >= 0;
  if (!ok) status.err |= ERR_FLASH;
  return ok;
}
void saveBias(uint32_t now) {
  core.biasChanged = !keep(kBiasId, &core.bias, sizeof core.bias);
  savedAt = now;                                         // also after a failure: the next attempt has to wait as long
  everSaved = true;
}

// ---- radio
enum class Air : uint8_t { off, fast, slow };
Air air = Air::off;
const bt_data kAdvert[] = {BT_DATA_BYTES(BT_DATA_FLAGS, BT_LE_AD_GENERAL | BT_LE_AD_NO_BREDR),
                           {BT_DATA_UUID128_ALL, 16, kService.val}};

// Fast for half a minute, then rarely: the values that Apple names in QA1931. Fails while the old connection is being put away, then
// the loop tries again.
void announce(Air want) {
  if (want == air) return;
  if (air != Air::off) { bt_le_adv_stop(); air = Air::off; }
  if (want == Air::off) return;
  const uint32_t interval = want == Air::fast ? 32 : 244;                    // 20 ms, 152.5 ms
  const bt_le_adv_param p = BT_LE_ADV_PARAM_INIT(BT_LE_ADV_OPT_CONN | BT_LE_ADV_OPT_USE_IDENTITY, interval, interval, NULL);
  const char* name = bt_get_name();
  const bt_data answer[] = {{BT_DATA_NAME_COMPLETE, uint8_t(strlen(name)), (const uint8_t*)name}};
  if (!bt_le_adv_start(&p, kAdvert, ARRAY_SIZE(kAdvert), answer, ARRAY_SIZE(answer))) air = want;
}
// `user`: the connection it was sent on. What an old one still reports does not count.
void onSent(bt_conn*, void* user) { if (uint32_t(uintptr_t(user)) == uint32_t(atomic_get(&links))) { atomic_inc(&sent); wake(); } }

void transmit(bt_conn* c) {
  for (atomic_val_t n = atomic_clear(&sent); n > 0; n--) outbox.sent();
  while (const ImuPacket* p = outbox.next(Board::micros())) {
    // Too small a connection would cut the packet. It waits until the phone has agreed on more, or grows too old.
    if (!c || bt_gatt_get_mtu(c) < sizeof *p + 3) return;
    bt_gatt_notify_params n = {};
    n.attr = &service.attrs[kImuAttr];
    n.data = p;
    n.len = sizeof *p;
    n.func = onSent;
    n.user_data = (void*)uintptr_t(atomic_get(&links));
    const int error = bt_gatt_notify_cb(c, &n);
    outbox.handed();
    if (error) { outbox.sent(); return; }                // not subscribed yet or going down
  }
}

// ---- loop
uint32_t linkSeen = 0, linkedAt = 0, tuned = 0, asks = 0, nextStatus = 0, nextSecond = 0, nextCheck = 0;
bool linked = false, watching = false;

void onStateSent(bt_conn*, void*) { atomic_clear(&stateSent); }
void report(bt_conn* c, uint32_t now) {
  const atomic_val_t number = atomic_get(&links);        // stateSent: the connection on which one is on its way, 0: none
  const uint8_t was = status.err;
  k_mutex_lock(&guard, K_FOREVER);
  status.state = core.state();
  status.err = (status.err & ERR_FLASH) | (plan.mode == Mode::live && !sensor.healthy() && now > 1000 ? ERR_IMU : 0) |
               (cell.value() && percent(cell.value()) <= 20 ? ERR_BATT_LOW : 0);
  status.batt_mV = uint16_t(cell.value());
  status.percent = uint8_t(percent(cell.value()));
  status.temp_C = sensor.healthy() ? int8_t(lroundf(core.temperature)) : INT8_MIN;
  const StatusPacket s = status;
  k_mutex_unlock(&guard);
  if (int32_t(now - nextStatus) < 0 && was == s.err) return;               // an error is reported at once
  if (!c) { nextStatus = now + 5000; return; }
  // One at a time: on a silent link they would use up the buffers, and then the call waits and the motion sensor runs over.
  if (atomic_get(&stateSent) == number) return;
  nextStatus = now + 5000;
  bt_gatt_notify_params n = {};
  n.attr = &service.attrs[kStatusAttr];
  n.data = &s;
  n.len = sizeof s;
  n.func = onStateSent;
  atomic_set(&stateSent, number);
  if (bt_gatt_notify_cb(c, &n)) atomic_clear(&stateSent);
}

void commands(uint32_t now) {
  if (atomic_clear(&ended)) {
    // A phone can come and go while the loop does something else. Then nobody noticed that the advertising has ended.
    bt_le_adv_stop();
    air = Air::off;
    core.disconnected();
    outbox.clear();
    plan.disconnected(now);
    linked = false;
  }
  Request r;
  while (!k_msgq_get(&requests, &r, K_NO_WAIT)) {
    // A command counts only for the connection it came with. The app sends everything again after a new one.
    if (r.link != uint32_t(atomic_get(&links))) continue;
    const bool was = core.streaming;
    if (core.command(r.bytes, r.length, r.atMs) == mos416::Ask::sleep) plan.sleepNow();     // blinking: the A1 has no light of its own
    if (was && !core.streaming) plan.stopped(now);
    if (r.bytes[0] == CMD_START || r.bytes[0] == CMD_STOP) while (outbox.next(INT64_MAX)) {}
  }
}

void enter(Mode m, bt_conn* c, uint32_t now) {
  if (m == Mode::sleep || m == Mode::empty) {
    if (core.biasChanged) saveBias(now);
    if (c) bt_conn_disconnect(c, BT_HCI_ERR_REMOTE_USER_TERM_CONN);
  }
  watching = m == Mode::empty ? sensor.off() : m != Mode::live && sensor.watch();
  nextCheck = now + 60000;
}

}  // namespace

int main() {
  const bool ready = board.begin(wake);
  status.side = board.right();
  for (int i = 0; i < 5; i++) cell.add(board.cell());
  // The battery comes first, so that even a sensor that crashes again and again stops in time.
  for (int i = 0; i < Plan::kConfirm; i++) plan.battery(nowMs(), cell.value());
  while (plan.mode == Mode::empty) {
    sensor.off();
    board.feed();
    k_msleep(5000);
    cell.add(board.cell());
    plan.battery(nowMs(), cell.value());
  }
  load();
  if (!ready || bt_enable(NULL)) {
    // Quick restarts would empty a battery that nobody measures. So everything stays off for 10 minutes before the next attempt.
    sensor.off();
    for (int i = 0; i < 120; i++) { board.feed(); k_msleep(5000); }
    board.restart();
  }
  bt_set_name(board.right() ? "MOS_RIGHT" : "MOS_LEFT");
  plan = Plan(nowMs());
  Mode mode = Mode::live;

  for (;;) {
    board.arm();
    k_sem_take(&work, mode == Mode::live ? K_MSEC(50) : K_MSEC(mode == Mode::rest ? 1000 : 5000));
    board.feed();
    const uint32_t now = nowMs();
    Link link;
    const uint32_t number = uint32_t(atomic_get(&links));
    if (link.conn && number != linkSeen) {
      linkSeen = number; linkedAt = now; linked = true;
      atomic_clear(&sent);
      outbox.clear();
      air = Air::off;                                    // the controller stopped it with the connection
      nextStatus = now;
    }
    commands(now);
    linked = linked && link.conn;
    if (!linked) core.streaming = false;

    const Mode next = plan.update(now, linked, core.streaming);
    if (next != mode) { mode = next; enter(mode, link.conn, now); }
    announce(link.conn || mode == Mode::sleep || mode == Mode::empty ? Air::off : mode == Mode::live ? Air::fast : Air::slow);

    if (mode == Mode::live) {
      sensor.service(core, [&](const ImuPacket& p) { outbox.push(p, Board::micros()); });
      if (sensor.moving) { sensor.moving = false; plan.moved(now); }
      transmit(link.conn);
    } else {
      if (board.line() && sensor.moved() == 1 && mode != Mode::empty) { plan.moved(now); wake(); }
      if (!watching || int32_t(now - nextCheck) >= 0) {
        nextCheck = now + 60000;
        watching = mode == Mode::empty ? sensor.off() : (watching && sensor.watching()) || sensor.watch();
        if (!watching) plan.cannotSleep(now);
      }
    }
    if (link.conn && linked && tuned != number) { tuned = number; asks = 0; }
    if (link.conn && linked && asks < 3 && now - linkedAt >= 3000 + asks * 5000) {
      // 30 to 45 ms, no skipped events, 2 s until a silent link counts as lost. The iPhone may refuse, and a phone that is just
      // changing the other connection does: so it is asked again twice.
      asks++;
      bt_conn_info info;
      const bt_le_conn_param p = {24, 36, 0, 200};
      if (!bt_conn_get_info(link.conn, &info) && info.le.timeout < p.timeout) bt_conn_le_param_update(link.conn, &p);
    }
    if (int32_t(now - nextSecond) >= 0) {
      nextSecond = now + 1000;
      cell.add(board.cell());
      plan.battery(now, cell.value());
      if (!core.streaming) {                             // writing stops the processor for a moment
        if (core.biasChanged && (!everSaved || now - savedAt > 600000)) saveBias(now);
        if (!mountKept) {
          k_mutex_lock(&guard, K_FOREVER); const CalibPacket m = mount; mountKept = true; k_mutex_unlock(&guard);
          keep(kMountId, &m, sizeof m);
        }
      }
      report(link.conn, now);
    } else if ((status.err & ERR_IMU) != (mode == Mode::live && !sensor.healthy() && now > 1000 ? ERR_IMU : 0)) report(link.conn, now);
  }
}
