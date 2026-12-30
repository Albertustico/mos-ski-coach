#if os(iOS)
import CoreBluetooth
import Foundation
import MosFusion

/// Seconds since the app was started. Keeps counting while the phone sleeps.
public enum MosClock {
    private static let start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    private static let startDate = Date()
    public static var now: Double {
        let s = start       // first: it is created on first use and must not be later than the reading
        return Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - s) / 1e9
    }
    public static var milliseconds: UInt32 { UInt32(truncatingIfNeeded: Int64(now * 1000)) }
    public static func date(_ t: Double) -> Date {
        _ = start
        return startDate.addingTimeInterval(t)
    }
    /// Call once at launch so that both start values belong together.
    public static func prepare() { _ = now; _ = startDate }
}

/// Connects MOS_LEFT and MOS_RIGHT. Everything, including the callbacks, runs on `queue`.
public final class SensorManager: NSObject, @unchecked Sendable {
    public let queue: DispatchQueue
    public var onPacket: ((Side, Data) -> Void)?
    /// `MosClock` time at which the packet of the current `onPacket` call arrived. Needed to replay the clock alignment.
    public private(set) var packetArrival = 0.0
    public var onSamples: (([SensorSample], Side) -> Void)?
    /// The time was sent to the sensor (`began` false), or its clock begins anew. Needed to replay the clock alignment.
    public var onClock: ((_ side: Side, _ t: Double, _ began: Bool) -> Void)?
    public var onInfo: ((Side, SensorInfo) -> Void)?
    public var onCalibration: ((Side, MountCalibration) -> Void)?
    /// Bluetooth switched off or not allowed: text for the UI, nil when everything is fine.
    public var onProblem: ((String?) -> Void)?
    /// Sensors to choose from for a side whose sensor was forgotten.
    public var onFound: ((Side, [SensorPairing.Candidate]) -> Void)?
    /// A command that was not sent because a recording is running, see `MosProtocol.allows`.
    public var onRefused: ((Side, MosProtocol.Command) -> Void)?

    private final class Link {
        var peripheral: CBPeripheral?
        var gate = LinkGate()
        /// Offered to the rider.
        var found: [CBPeripheral] = []
        var characteristics: [CBUUID: CBCharacteristic] = [:]
        var info = SensorInfo()
        var attempt = 0
        var recovery = PacketRecovery()
        var clock = PacketClock()
        var syncedAt = -Double.infinity
        /// Mountings on their way to the sensor and the last one of them. It is read back when all of them have arrived.
        var mounts = 0, mount: Data?
        /// The last `liftMode` command. A sensor that was away starts without it.
        var generous = false
        /// The counter, the clock and the rate of the sensor may all be different after this.
        func restart() { recovery = PacketRecovery(); clock = PacketClock() }
        /// The connection is gone.
        func close() {
            restart()
            info.link = SensorLink()
            mounts = 0; mount = nil
            info.connected = false
            characteristics = [:]
        }
    }

    private static let service = CBUUID(string: MosProtocol.service)
    private static let imu = CBUUID(string: MosProtocol.imu)
    private static let control = CBUUID(string: MosProtocol.control)
    private static let status = CBUUID(string: MosProtocol.status)
    private static let calibration = CBUUID(string: MosProtocol.calibration)
    private static let backoff: [Double] = [1, 2, 5, 10]

    private var central: CBCentralManager?
    private let links: [Side: Link] = [.left: Link(), .right: Link()]
    private let pairing = SensorPairing()
    /// Brought back by iOS although they are not paired any more.
    private var strays: [CBPeripheral] = []
    private var streaming = false
    private var problems = SensorProblems() { didSet { if problems.text != oldValue.text { onProblem?(problems.text) } } }
    private var syncTimer: DispatchSourceTimer?

    public init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    /// Creates the central. iOS asks for the Bluetooth permission at this point.
    public func activate() {
        queue.async { [self] in
            guard central == nil else { return }
            central = CBCentralManager(delegate: self, queue: queue,
                                       options: [CBCentralManagerOptionRestoreIdentifierKey: "mos.central"])
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 30, repeating: 30)
            timer.setEventHandler { [weak self] in
                for side in Side.allCases { self?.syncTime(side) }
            }
            timer.resume()
            syncTimer = timer
        }
    }

    public func setStreaming(_ on: Bool) {
        queue.async { [self] in
            streaming = on
            for side in Side.allCases {
                links[side]?.restart()
                onClock?(side, MosClock.now, true)
                links[side]?.info.link.stream(on && links[side]?.info.connected == true)
                if on { syncTime(side) }
                write(on ? .start : .stop, side)
            }
        }
    }

    /// Not during a recording if the command would interrupt it, see `onRefused`.
    public func send(_ command: MosProtocol.Command, to side: Side) {
        queue.async { [self] in
            guard MosProtocol.allows(command, recording: streaming) else { onRefused?(side, command); return }
            if case .liftMode(let on) = command { links[side]?.generous = on }
            write(command, side)
        }
    }

    public func store(_ c: MountCalibration, side: Side) {
        queue.async { [self] in
            guard let link = links[side], link.info.connected, let p = link.peripheral, let ch = link.characteristics[Self.calibration] else { return }
            let data = MosProtocol.encode(c)
            guard p.maximumWriteValueLength(for: .withResponse) >= data.count else { link.info.link.mount = .failed; return }
            link.mounts += 1; link.mount = data
            link.info.link.mount = .sent
            p.writeValue(data, for: ch, type: .withResponse)
        }
    }

    /// Drops the sensor of this side. Another one is only offered, see `onFound`. Call it on `queue`. Refused while the sensors are recording.
    public func forget(_ side: Side) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !streaming, let link = links[side] else { return false }
        let old = link.peripheral
        let on = central?.state == .poweredOn
        // decided and stored first, because the disconnect takes its time
        pairing.forget(side)
        link.gate.release(connected: on && old?.state == .connected)
        link.peripheral = nil
        link.close()
        link.attempt = 0
        // the count goes on, so that nothing of the old sensor passes for a value of the next connection
        var info = SensorInfo()
        info.epoch = link.info.epoch
        link.info = info
        old?.delegate = nil
        if on, let old { central?.cancelPeripheralConnection(old) }      // without Bluetooth there is no connection to end
        onInfo?(side, info)
        problems.forget(side)
        offer(side, [])
        searchAgain()
        return true
    }

    /// The rider has chosen one of the sensors of `onFound`.
    public func choose(_ sensor: UUID, for side: Side) {
        queue.async { [self] in
            guard let p = links[side]?.found.first(where: { $0.identifier == sensor }), adopt(p, side: side) else { return }
            offer(side, [])
            if let info = links[side]?.info { onInfo?(side, info) }
            connect(side)
            scanIfNeeded()
        }
    }

    // MARK: internals

    private func offer(_ side: Side, _ sensors: [CBPeripheral]) {
        links[side]?.found = sensors
        let old = pairing.forgotten(side)
        onFound?(side, sensors.map { .init(id: $0.identifier, isOld: $0.identifier == old) })
    }

    /// A running search reports every sensor only once, also one that was ignored.
    private func searchAgain() {
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
        scanIfNeeded()
    }

    private func write(_ command: MosProtocol.Command, _ side: Side) {
        guard let link = links[side], link.info.connected, let ch = link.characteristics[Self.control] else { return }
        // the time sync must not wait for a confirmation
        var type = CBCharacteristicWriteType.withResponse
        if case .timeSync = command { type = .withoutResponse }
        link.peripheral?.writeValue(command.data, for: ch, type: type)
    }

    private func syncTime(_ side: Side) {
        guard let link = links[side], link.info.connected else { return }
        link.syncedAt = MosClock.now
        link.clock.syncSent(at: link.syncedAt)
        onClock?(side, link.syncedAt, false)
        write(.timeSync(MosClock.milliseconds), side)
    }

    /// The side whose present connection this is. nil for a sensor that was forgotten and still reports something.
    private func side(of p: CBPeripheral) -> Side? {
        Side.allCases.first { links[$0]?.gate.accepts(p.identifier) == true }
    }

    @discardableResult private func adopt(_ p: CBPeripheral, side: Side) -> Bool {
        guard links[side]?.gate.claim(p.identifier) == true else { return false }
        links[side]?.peripheral = p
        links[side]?.info.identifier = p.identifier
        p.delegate = self
        pairing.pair(p.identifier, as: side)
        return true
    }

    private func connect(_ side: Side) {
        guard let central, central.state == .poweredOn, let p = links[side]?.peripheral else { return }
        if p.state == .connected, links[side]?.gate.link(p.identifier) == true {
            p.discoverServices([Self.service])
        } else {
            central.connect(p)      // does not time out, iOS waits until the sensor appears
        }
    }

    private func scanIfNeeded() {
        guard let central, central.state == .poweredOn else { return }
        if links.values.contains(where: { $0.peripheral == nil }) {
            central.scanForPeripherals(withServices: [Self.service])
        } else {
            central.stopScan()
        }
    }

    private func lost(_ side: Side) {
        guard let link = links[side] else { return }
        link.close()
        onInfo?(side, link.info)
        guard let ticket = link.gate.ticket else { return }
        let delay = Self.backoff[min(link.attempt, Self.backoff.count - 1)]
        link.attempt += 1
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.links[side]?.gate.isValid(ticket) == true else { return }
            self.connect(side)
        }
    }

    /// A connection has ended or an attempt has failed, perhaps that of a sensor which was replaced in the meantime.
    private func ended(_ p: CBPeripheral) {
        for side in Side.allCases {
            switch links[side]?.gate.end(p.identifier) {
            case .ours: lost(side)
            case .left: searchAgain()       // now it can be found and chosen again
            case .foreign, nil: break
            }
        }
    }
}

extension SensorManager: CBCentralManagerDelegate {
    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        for p in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            if let s = pairing.side(of: p.identifier) { adopt(p, side: s) } else { strays.append(p) }
        }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: problems.bluetooth = nil
        case .unauthorized: problems.bluetooth = "Bluetooth is not allowed for this app. Open Settings → Privacy & Security → Bluetooth."
        case .poweredOff: problems.bluetooth = "Bluetooth is off."
        default: return
        }
        guard central.state == .poweredOn else {
            for side in Side.allCases {
                guard let link = links[side] else { continue }
                link.gate.bluetoothLost()
                if !link.found.isEmpty { offer(side, []) }
                guard link.info.connected else { continue }
                link.close()
                onInfo?(side, link.info)
            }
            return
        }
        for p in strays { central.cancelPeripheralConnection(p) }
        strays = []
        for side in Side.allCases {
            if links[side]?.peripheral == nil, let id = pairing.paired(side),
               let p = central.retrievePeripherals(withIdentifiers: [id]).first {
                adopt(p, side: side)
            }
            connect(side)
        }
        scanIfNeeded()
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        switch pairing.decision(for: peripheral.identifier, name: name ?? peripheral.name) {
        case .ignore: break
        case .pair(let s):
            guard adopt(peripheral, side: s) else { return }
            connect(s)
            scanIfNeeded()
        case .offer(let s):
            guard let link = links[s], link.gate.owner == nil, !link.gate.leaving.contains(peripheral.identifier),
                  !link.found.contains(where: { $0.identifier == peripheral.identifier }) else { return }
            offer(s, link.found + [peripheral])
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard Side.allCases.contains(where: { links[$0]?.gate.link(peripheral.identifier) == true }) else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.discoverServices([Self.service])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        ended(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ended(peripheral)
    }
}

extension SensorManager: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }

    /// The old characteristics are void although the connection stays. The side is looked up again like after a disconnect.
    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard invalidatedServices.contains(where: { $0.uuid == Self.service }), side(of: peripheral) != nil else { return }
        ended(peripheral)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let side = side(of: peripheral), let link = links[side] else { return }
        for c in service.characteristics ?? [] {
            link.characteristics[c.uuid] = c
            // iOS does not report it again for a connection that it has kept
            if c.uuid == Self.imu, c.isNotifying { link.info.link.subscribed = true }
            if [Self.imu, Self.status].contains(c.uuid) { peripheral.setNotifyValue(true, for: c) }
            if [Self.status, Self.calibration].contains(c.uuid) { peripheral.readValue(for: c) }
        }
        guard service.uuid == Self.service, let new = link.gate.open(peripheral.identifier) else { return }
        link.attempt = 0
        if new { link.info.epoch += 1; link.info.timeGaps = 0; link.info.packets = 0; onClock?(side, MosClock.now, true) }
        link.info.connected = true
        link.info.link.stream(streaming)
        onInfo?(side, link.info)
        syncTime(side)
        if streaming { write(.start, side); write(.liftMode(link.generous), side) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, let side = side(of: peripheral), let link = links[side] else { return }
        switch characteristic.uuid {
        case Self.imu:
            guard let p = MosProtocol.decodeImu(data) else { link.info.link.unreadable(data.count); return }     // reported with the next status
            guard link.info.link.checked, !link.info.imuError else { return }
            link.info.link.received(p)
            let now = MosClock.now
            let samples = link.recovery.accept(link.clock.align(p, arrival: now))
            // these are reported with the next status
            if let rate = p.rate { link.info.rate = rate }
            if !samples.isEmpty { link.info.packets += 1 }
            if samples.first?.afterTimeGap == true { link.info.timeGaps += 1 }
            // a write without response can get lost, do not wait for the next regular one
            if link.clock.needsSync, now - link.syncedAt > 2 { syncTime(side) }
            packetArrival = now
            if !samples.isEmpty { onPacket?(side, data) }
            if !samples.isEmpty { onSamples?(samples, side) }
        case Self.status:
            guard let s = MosProtocol.decodeStatus(data) else { return }
            link.info.take(s, as: side, at: MosClock.now)
            problems.status(s.side, of: side)
            onInfo?(side, link.info)
        case Self.calibration:
            if link.mounts == 0, let mount = link.mount { link.info.link.mount = data == mount ? .confirmed : .failed; link.mount = nil }
            if let c = MosProtocol.decodeCalibration(data) { onCalibration?(side, c) }
        default:
            break
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let side = side(of: peripheral), let link = links[side] else { return }
        if error != nil { link.info.link.failures += 1 }
        if characteristic.uuid == Self.imu { link.info.link.subscribed = error == nil && characteristic.isNotifying }
        onInfo?(side, link.info)
    }

    /// The answer to a command. Nothing is sent again by itself. An accepted mounting is not a stored one, so it is read back.
    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let side = side(of: peripheral), let link = links[side] else { return }
        if error != nil { link.info.link.failures += 1 }
        guard characteristic.uuid == Self.calibration, link.mounts > 0 else { return }
        link.mounts -= 1
        guard link.mounts == 0 else { return }
        link.info.link.mount = error == nil ? .accepted : .failed
        if error == nil { peripheral.readValue(for: characteristic) } else { link.mount = nil }
    }
}
#endif
