/* Plays the iPhone: the same order of steps as SensorManager.swift. Writes down what arrives and when.
 *   P <side> <arrival us> <88 bytes hex>    S <side> <arrival us> <9 bytes hex>    D <side> <diagnosis hex>    E <side> <us> <event>
 */
#include <math.h>
#include <string.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/kernel.h>
#include "bs_types.h"
#include "bs_tracing.h"
#include "bsim_args_runner.h"
#include "posix_native_task.h"

static double record_from, record_to, sleep_at;        /* NAN if not given */
static void add_options(void)
{
	static bs_args_struct_t a[] = {
		{.option = "from", .name = "s", .type = 'f', .dest = &record_from, .descript = "recording starts"},
		{.option = "to", .name = "s", .type = 'f', .dest = &record_to, .descript = "recording ends"},
		{.option = "sleep", .name = "s", .type = 'f', .dest = &sleep_at, .descript = "the app sends both sensors to sleep"},
		ARG_TABLE_ENDMARKER};
	bs_add_extra_dynargs(a);
}
NATIVE_TASK(add_options, PRE_BOOT_1, 5);

static struct side {
	const char *name;
	struct bt_conn *conn;
	struct bt_gatt_exchange_params mtu;
	struct bt_gatt_discover_params find;
	struct bt_gatt_subscribe_params imu, status;
	struct bt_gatt_write_params write;
	struct bt_gatt_read_params read;
	uint16_t handle[6];
	uint8_t mount[40];
	bool ready, on;
	int64_t retry;
} sides[2] = {{.name = "MOS_LEFT"}, {.name = "MOS_RIGHT"}};
static bool connecting;                         /* one attempt at a time */

static int64_t us(void) { return k_ticks_to_us_floor64(k_uptime_ticks()); }
static int number(struct side *s) { return s - sides; }
static void event(struct side *s, const char *text, int value) { printk("E %d %lld %s %d\n", number(s), us(), text, value); }
static void row(char kind, struct side *s, const uint8_t *b, int n)
{
	static char hex[2 * 100 + 1];

	bin2hex(b, MIN(n, 100), hex, sizeof(hex));
	printk("%c %d %lld %s\n", kind, number(s), us(), hex);
}

static void command(struct side *s, const uint8_t *b, int n)
{
	int e = bt_gatt_write_without_response(s->conn, s->handle[2], b, n, false);

	if (e) {
		event(s, "write failed", e);
	}
}
static void sync(struct side *s)
{
	uint32_t ms = us() / 1000;
	uint8_t b[5] = {3, ms, ms >> 8, ms >> 16, ms >> 24};

	command(s, b, 5);
	event(s, "synced", 0);
}

static uint8_t got_imu(struct bt_conn *c, struct bt_gatt_subscribe_params *p, const void *d, uint16_t n)
{
	if (d) {
		row('P', CONTAINER_OF(p, struct side, imu), d, n);
	}
	return BT_GATT_ITER_CONTINUE;
}
static uint8_t got_status(struct bt_conn *c, struct bt_gatt_subscribe_params *p, const void *d, uint16_t n)
{
	if (d) {
		row('S', CONTAINER_OF(p, struct side, status), d, n);
	}
	return BT_GATT_ITER_CONTINUE;
}
static uint8_t got_mount(struct bt_conn *c, uint8_t err, struct bt_gatt_read_params *p, const void *d, uint16_t n)
{
	struct side *s = CONTAINER_OF(p, struct side, read);

	event(s, "mounting read back, same", !err && d && n == 40 && !memcmp(d, s->mount, 40));
	return BT_GATT_ITER_STOP;
}
static void wrote_mount(struct bt_conn *c, uint8_t err, struct bt_gatt_write_params *p)
{
	struct side *s = CONTAINER_OF(p, struct side, write);

	s->read = (struct bt_gatt_read_params){.func = got_mount, .handle_count = 1, .single = {.handle = s->handle[4]}};
	bt_gatt_read(c, &s->read);
}
static uint8_t got_diagnosis(struct bt_conn *c, uint8_t err, struct bt_gatt_read_params *p, const void *d, uint16_t n)
{
	if (d) {
		row('D', CONTAINER_OF(p, struct side, read), d, n);
	}
	return BT_GATT_ITER_STOP;
}

static uint8_t found(struct bt_conn *c, const struct bt_gatt_attr *a, struct bt_gatt_discover_params *p)
{
	struct side *s = CONTAINER_OF(p, struct side, find);

	if (a) {
		struct bt_gatt_chrc *ch = a->user_data;

		if (ch->uuid->type == BT_UUID_TYPE_128 && BT_UUID_128(ch->uuid)->val[12] < 6 && BT_UUID_128(ch->uuid)->val[13] == 0x73) {
			s->handle[BT_UUID_128(ch->uuid)->val[12]] = ch->value_handle;
		}
		return BT_GATT_ITER_CONTINUE;
	}
	s->imu = (struct bt_gatt_subscribe_params){.notify = got_imu, .value = BT_GATT_CCC_NOTIFY,
		.value_handle = s->handle[1], .ccc_handle = s->handle[1] + 1};
	s->status = (struct bt_gatt_subscribe_params){.notify = got_status, .value = BT_GATT_CCC_NOTIFY,
		.value_handle = s->handle[3], .ccc_handle = s->handle[3] + 1};
	atomic_set_bit(s->imu.flags, BT_GATT_SUBSCRIBE_FLAG_VOLATILE);
	atomic_set_bit(s->status.flags, BT_GATT_SUBSCRIBE_FLAG_VOLATILE);
	int e = bt_gatt_subscribe(c, &s->imu);

	event(s, "subscribed", e ? e : bt_gatt_subscribe(c, &s->status));
	sync(s);
	for (int i = 0; i < 40; i++) {
		s->mount[i] = i + number(s);
	}
	s->write = (struct bt_gatt_write_params){.func = wrote_mount, .handle = s->handle[4], .data = s->mount, .length = 40};
	event(s, "mounting written", bt_gatt_write(c, &s->write));
	s->ready = true;
	s->on = false;
	return BT_GATT_ITER_STOP;
}
static void agreed(struct bt_conn *c, uint8_t err, struct bt_gatt_exchange_params *p)
{
	struct side *s = CONTAINER_OF(p, struct side, mtu);

	event(s, "MTU", bt_gatt_get_mtu(c));
	s->find = (struct bt_gatt_discover_params){.func = found, .start_handle = 1, .end_handle = 0xffff, .type = BT_GATT_DISCOVER_CHARACTERISTIC};
	bt_gatt_discover(c, &s->find);
}

static struct side *of(struct bt_conn *c) { return sides[0].conn == c ? &sides[0] : sides[1].conn == c ? &sides[1] : NULL; }
static void connected(struct bt_conn *c, uint8_t err)
{
	struct side *s = of(c);

	connecting = false;
	if (err) {
		bt_conn_unref(c);
		s->conn = NULL;
		return;
	}
	event(s, "connected", 0);
	s->mtu.func = agreed;
	bt_gatt_exchange_mtu(c, &s->mtu);
}
static void disconnected(struct bt_conn *c, uint8_t reason)
{
	struct side *s = of(c);

	event(s, "disconnected, reason", reason);
	bt_conn_unref(c);
	s->conn = NULL;
	s->ready = s->on = false;
	s->retry = us() + 1000000;
}
static void updated(struct bt_conn *c, uint16_t interval, uint16_t latency, uint16_t timeout) { event(of(c), "interval", interval); event(of(c), "timeout", timeout); }
BT_CONN_CB_DEFINE(callbacks) = {.connected = connected, .disconnected = disconnected, .le_param_updated = updated};

static bool name(struct bt_data *d, void *to)
{
	if (d->type == BT_DATA_NAME_COMPLETE) {
		memcpy(to, d->data, MIN(d->data_len, 15));
	}
	return true;
}
static void seen(const bt_addr_le_t *a, int8_t rssi, uint8_t type, struct net_buf_simple *b)
{
	char n[16] = {0};

	bt_data_parse(b, name, n);
	for (int i = 0; i < 2; i++) {
		struct side *s = &sides[i];

		if (connecting || s->conn || us() < s->retry || strcmp(n, s->name)) {
			continue;
		}
		event(s, "found", 0);
		connecting = true;
		bt_le_scan_stop();
		if (bt_conn_le_create(a, BT_CONN_LE_CREATE_CONN, BT_LE_CONN_PARAM(24, 24, 0, 72), &s->conn)) {
			connecting = false;
		}
	}
}

int main(void)
{
	bool slept = false;
	int64_t synced = 0, asked = 0;

	record_from = isnan(record_from) ? 3 : record_from;
	record_to = isnan(record_to) ? 1e9 : record_to;
	sleep_at = isnan(sleep_at) ? 0 : sleep_at;
	bt_enable(NULL);
	for (;;) {
		double t = us() * 1e-6;

		if (!connecting && (!sides[0].conn || !sides[1].conn)) {
			bt_le_scan_start(BT_LE_SCAN_ACTIVE, seen);
		}
		for (int i = 0; i < 2; i++) {
			struct side *s = &sides[i];
			bool want = t >= record_from && t < record_to;

			if (s->ready && s->on != want) {
				uint8_t b[2] = {want ? 1 : 2}, lift[2] = {8, 0};

				s->on = want;
				sync(s);
				command(s, b, 1);
				command(s, lift, 2);
				event(s, "recording", want);
			}
			if (s->ready && sleep_at && t > sleep_at && !slept) {
				uint8_t b = 6;

				command(s, &b, 1);
			}
			if (s->ready && us() - synced > 30000000) {
				sync(s);
			}
			if (s->ready && us() - asked > 10000000) {
				s->read = (struct bt_gatt_read_params){.func = got_diagnosis, .handle_count = 1, .single = {.handle = s->handle[5]}};
				bt_gatt_read(s->conn, &s->read);
			}
		}
		slept |= sleep_at && t > sleep_at;
		if (us() - synced > 30000000) {
			synced = us();
		}
		if (us() - asked > 10000000) {
			asked = us();
		}
		k_msleep(50);
	}
	return 0;
}
