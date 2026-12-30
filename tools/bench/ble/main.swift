import CoreBluetooth
import MosBLE
import MosFusion
var bad = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { bad += 1 } }
let d = UserDefaults.standard
func wipe() { for s in ["left","right"] { d.removeObject(forKey: "sensor.\(s)"); d.removeObject(forKey: "sensor.forgotten.\(s)") } }
wipe()
let q = DispatchQueue(label: "q"), m = SensorManager(queue: q)
var info: [Side: SensorInfo] = [:], found: [Side: [SensorPairing.Candidate]] = [:]
m.onInfo = { info[$0] = $1 }; m.onFound = { found[$0] = $1 }
var clocks: [(side: Side, began: Bool)] = []
m.onClock = { side, _, began in clocks.append((side, began)) }
func on(_ f: () -> Void) { q.sync(execute: f) }
m.activate(); on {}
let c = CBCentralManager.last!
func char(_ p: CBPeripheral, _ u: String) -> CBCharacteristic { p.services![0].characteristics!.first { $0.uuid == CBUUID(string: u) }! }
func make(_ n: String) -> CBPeripheral { let p = CBPeripheral(n); p.services = [CBService(MosProtocol.service, [MosProtocol.imu, MosProtocol.control, MosProtocol.status, MosProtocol.calibration].map(CBCharacteristic.init))]; return p }
func see(_ p: CBPeripheral) { m.centralManager(c, didDiscover: p, advertisementData: ["n": p.name!], rssi: -50) }
func join(_ p: CBPeripheral) { p.state = .connected; m.centralManager(c, didConnect: p); m.peripheral(p, didDiscoverCharacteristicsFor: p.services![0], error: nil) }
func status(_ p: CBPeripheral, _ pct: UInt8, side: UInt8) { let ch = char(p, MosProtocol.status); ch.value = Data([side, 2, 2, 249, 0xD6, 0x0D, 0, 2, pct]); m.peripheral(p, didUpdateValueFor: ch, error: nil) }
func drop(_ p: CBPeripheral) { p.state = .disconnected; m.centralManager(c, didDisconnectPeripheral: p, error: nil) }
let old = make("MOS_LEFT"), new = make("MOS_LEFT"), right = make("MOS_RIGHT")
on { m.centralManagerDidUpdateState(c); see(old); see(right); join(old); join(right); status(old, 27, side: 0); status(right, 60, side: 1) }
check(info[.left]?.battery == 27 && info[.right]?.battery == 60, "both sides connected with status")
let r0 = info[.right]
check(clocks.filter { $0.side == .left }.map(\.began) == [true, false], "a connection begins a clock, then the time is sent")
clocks = []
m.setStreaming(true); on { check(!m.forget(.left), "refused while streaming") }
check(clocks.filter { $0.side == .right }.map(\.began) == [true, false], "START does the same")
m.setStreaming(false)
let epoch = info[.left]!.epoch
on { check(m.forget(.left), "forgotten") }
check(info[.left]?.connected == false && info[.left]?.power == nil && info[.left]?.identifier == nil && info[.left]?.firmware == nil, "nothing of the old sensor left")
check(c.cancels == [old.identifier], "old one cancelled, only that")
on { see(old); status(old, 11, side: 0); m.peripheral(old, didDiscoverCharacteristicsFor: old.services![0], error: nil) }
check(info[.left]?.connected == false && info[.left]?.power == nil && (found[.left] ?? []).isEmpty, "status and services before the disconnect are ignored")
on { see(new) }
check(found[.left]?.map(\.id) == [new.identifier] && !c.connects.contains(new.identifier), "replacement offered, not taken")
m.choose(new.identifier, for: .left); on {}
check(c.connects.last == new.identifier && d.string(forKey: "sensor.left") == new.identifier.uuidString, "chosen and stored")
on { join(new); status(new, 90, side: 0) }
let l = info[.left]; check(l?.battery == 90 && l!.epoch > epoch, "new values, later epoch")
let n = c.connects.count
on { drop(old); status(old, 11, side: 0); m.centralManager(c, didConnect: old); m.centralManager(c, didFailToConnect: old, error: nil) }
Thread.sleep(forTimeInterval: 1.3); on {}
check(info[.left] == l && info[.right] == r0 && c.connects.count == n, "late callbacks change neither side")
// planned retry of a sensor that is then forgotten
on { drop(new) }; on { _ = m.forget(.left) }
on { see(old) }; check(found[.left]?.first?.isOld == false, "the first sensor is offered as another one")
m.choose(old.identifier, for: .left); on {}
let k = c.connects.count; Thread.sleep(forTimeInterval: 1.3); on {}
check(c.connects.count == k, "the planned retry of the forgotten one does nothing")
on { join(old); status(old, 50, side: 0); drop(old) }
Thread.sleep(forTimeInterval: 1.3); on {}
check(c.connects.count == k + 1, "an ordinary disconnect still reconnects")
// restart: iOS restores the forgotten one
on { _ = m.forget(.left) }
old.state = .connected
let m2 = SensorManager(queue: q); m2.activate(); on {}; let c2 = CBCentralManager.last!; c2.known = [old, right]; right.state = .connected; right.looked = 0
on { m2.centralManager(c2, willRestoreState: ["p": [old, right]]); m2.centralManagerDidUpdateState(c2) }
check(c2.cancels == [old.identifier] && c2.connects.isEmpty && right.looked == 1, "restored: old one given back, right one continues")
// everyday life: both sensors known, app opened again, nothing restored by iOS
wipe()
d.set(old.identifier.uuidString, forKey: "sensor.left"); d.set(right.identifier.uuidString, forKey: "sensor.right")
old.state = .disconnected; right.state = .disconnected
let m3 = SensorManager(queue: q); m3.onInfo = { info[$0] = $1 }; found = [:]; m3.onFound = { found[$0] = $1 }
m3.activate(); on {}; let c3 = CBCentralManager.last!; c3.known = [old, right]
on { m3.centralManagerDidUpdateState(c3) }
check(Set(c3.connects) == [old.identifier, right.identifier] && found.isEmpty, "restart: both known sensors connect by themselves")
func join3(_ p: CBPeripheral, _ side: UInt8) { p.state = .connected; m3.centralManager(c3, didConnect: p); m3.peripheral(p, didDiscoverCharacteristicsFor: p.services![0], error: nil)
    let ch = char(p, MosProtocol.status); ch.value = Data([side, 2, 2, 249, 0xD6, 0x0D, 0, 2, 70]); m3.peripheral(p, didUpdateValueFor: ch, error: nil) }
on { join3(old, 0); join3(right, 1) }
check(info[.left]?.connected == true && info[.right]?.connected == true && info[.right]?.battery == 70, "restart: both deliver values")
// Bluetooth off and on again
on { c3.state = .poweredOff; old.state = .disconnected; right.state = .disconnected; m3.centralManagerDidUpdateState(c3) }
check(info[.left]?.connected == false && info[.right]?.connected == false, "Bluetooth off: no values")
let n3 = c3.connects.count
on { c3.state = .poweredOn; m3.centralManagerDidUpdateState(c3) }
check(c3.connects.count == n3 + 2, "Bluetooth on: both connect again")
// iOS lost the identifiers, for example after the phone was reset: the names find them
let m4 = SensorManager(queue: q); m4.activate(); on {}; let c4 = CBCentralManager.last!; c4.known = []
let l2 = make("MOS_LEFT")
on { m4.centralManagerDidUpdateState(c4); m4.centralManager(c4, didDiscover: l2, advertisementData: ["n": "MOS_LEFT"], rssi: -50) }
check(c4.connects == [l2.identifier], "unknown identifiers: found by name")
// N52: steps of one connection
let l5 = c3.known[0]; l5.written = []; l5.reads = []
struct Refused: Error {}
let imu5 = char(l5, MosProtocol.imu), cal5 = char(l5, MosProtocol.calibration), ctl5 = char(l5, MosProtocol.control)
on { l5.state = .connected; m3.centralManager(c3, didConnect: l5); m3.peripheral(l5, didDiscoverCharacteristicsFor: l5.services![0], error: nil) }
check(info[.left]?.connected == true && info[.left]?.stage == .connected, "services alone: connected, not ready")
func status5() { let ch = char(l5, MosProtocol.status); ch.value = Data([0, 2, 2, 249, 0xD6, 0x0D, 0, 2, 70]); m3.peripheral(l5, didUpdateValueFor: ch, error: nil) }
on { status5() }
check(info[.left]?.stage == .connected, "status without a subscription: not ready")
on { m3.peripheral(l5, didUpdateNotificationStateFor: imu5, error: Refused()) }
check(info[.left]?.stage == .connected && info[.left]?.link.failures == 1, "failed subscription is counted")
on { imu5.isNotifying = true; m3.peripheral(l5, didUpdateNotificationStateFor: imu5, error: nil) }
check(info[.left]?.stage == .ready, "status and subscription: ready")
m3.setStreaming(true); on { imu5.value = Data(count: 20); for _ in 0..<3 { m3.peripheral(l5, didUpdateValueFor: imu5, error: nil) }; status5() }
check(info[.left]?.link.unreadable == 3 && info[.left]?.packets == 0 && info[.left]?.stage == .ready, "cut off packets are counted, never measured")
let mount5 = MountCalibration(rBS: .identity, theta0: 0.02)
func written5() -> [Data] { l5.written.filter { $0.1 == cal5.uuid }.map(\.0) }
m3.store(mount5, side: .left); on { status5() }
check(info[.left]?.link.mount == .sent && written5().count == 1, "mounting sent")
l5.reads = []
on { m3.peripheral(l5, didWriteValueFor: cal5, error: nil); status5() }
check(info[.left]?.link.mount == .accepted && l5.reads == [cal5.uuid], "accepted is not confirmed, it is read back")
on { cal5.value = written5()[0]; m3.peripheral(l5, didUpdateValueFor: cal5, error: nil); status5() }
check(info[.left]?.link.mount == .confirmed, "read back and the same")
m3.store(mount5, side: .left); on { m3.peripheral(l5, didWriteValueFor: cal5, error: nil); cal5.value = Data(count: 40); m3.peripheral(l5, didUpdateValueFor: cal5, error: nil); status5() }
check(info[.left]?.link.mount == .failed && written5().count == 2, "another value: failed, and not written again by itself")
on { m3.peripheral(l5, didWriteValueFor: ctl5, error: Refused()); status5() }
check(info[.left]?.link.failures == 2, "failed command is counted")
// N149: a warning goes with its own cause
var told: [String?] = []; m3.onProblem = { told.append($0) }
let r5 = c3.known[1]
func side5(_ p: CBPeripheral, _ says: UInt8) { let ch = char(p, MosProtocol.status); ch.value = Data([says, 2, 2, 249, 0xD6, 0x0D, 0, 2, 70]); m3.peripheral(p, didUpdateValueFor: ch, error: nil) }
on { r5.state = .connected; m3.centralManager(c3, didConnect: r5); m3.peripheral(r5, didDiscoverCharacteristicsFor: r5.services![0], error: nil); side5(l5, 1); side5(l5, 1); side5(r5, 1) }
check(told.count == 1 && told[0] != nil && info[.left]?.imuError == true, "wrong side: told once, the other sensor does not end it")
on { side5(l5, 0) }
check(told.count == 2 && told[1] == nil && info[.left]?.imuError == false, "right side again: the warning goes")
// N153: the services change while the connection stays
let epoch5 = info[.left]!.epoch, right5 = info[.right]
l5.looked = 0; l5.written = []
on { m3.peripheral(l5, didModifyServices: [CBService("180F", [])]) }
check(info[.left]?.connected == true, "another service: nothing happens")
on { m3.peripheral(l5, didModifyServices: [l5.services![0]]) }
check(info[.left]?.connected == false && info[.left]?.link.subscribed == false && info[.right] == right5, "our service is void: left not ready, right untouched")
m3.send(.liftMode(true), to: .left); on { status5(); imu5.value = Data(count: 20); m3.peripheral(l5, didUpdateValueFor: imu5, error: nil) }
check(l5.written.isEmpty && info[.left]?.connected == false, "nothing is sent to or taken from the old characteristics")
Thread.sleep(forTimeInterval: 1.3); on {}
check(l5.looked == 1, "looked up again on the same connection")
on { m3.peripheral(l5, didDiscoverCharacteristicsFor: l5.services![0], error: nil); m3.peripheral(l5, didUpdateNotificationStateFor: imu5, error: nil); status5() }
check(info[.left]?.connected == true && info[.left]?.epoch == epoch5 + 1 && info[.left]?.link.checked == true && info[.left]?.identifier == l5.identifier, "ready again with a new epoch and the same sensor")
on { l5.state = .disconnected; m3.centralManager(c3, didDisconnectPeripheral: l5, error: nil) }
check(info[.left]?.link.checked == false && info[.left]?.link.failures == 0 && info[.left]?.stage == .searching, "nothing of it is left after the connection")
wipe(); print(bad == 0 ? "ALL OK" : "\(bad) FAILED")
