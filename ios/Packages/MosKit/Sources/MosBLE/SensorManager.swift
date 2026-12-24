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
    public var onInfo: ((Side, SensorInfo) -> Void)?
    public var onCalibration: ((Side, MountCalibration) -> Void)?
    /// Bluetooth switched off or not allowed: text for the UI, nil when everything is fine.
    public var onProblem: ((String?) -> Void)?
    /// A command that was not sent because a recording is running, see `MosProtocol.allows`.
    public var onRefused: ((Side, MosProtocol.Command) -> Void)?

    private final class Link {
        var peripheral: CBPeripheral?
        var characteristics: [CBUUID: CBCharacteristic] = [:]
        var info = SensorInfo()
        var attempt = 0
        var recovery = PacketRecovery()
        var clock = PacketClock()
        var syncedAt = -Double.infinity
        /// A status of this connection has shown that it is the right sensor with a working IMU.
        var checked = false
        /// The counter, the clock and the rate of the sensor may all be different after this.
        func restart() { recovery = PacketRecovery(); clock = PacketClock() }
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
    private var streaming = false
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
                if on { syncTime(side) }
                write(on ? .start : .stop, side)
            }
        }
    }

    /// Not during a recording if the command would interrupt it, see `onRefused`.
    public func send(_ command: MosProtocol.Command, to side: Side) {
        queue.async { [self] in
            guard MosProtocol.allows(command, recording: streaming) else { onRefused?(side, command); return }
            write(command, side)
        }
    }

    public func store(_ c: MountCalibration, side: Side) {
        queue.async { [self] in
            guard let link = links[side], let ch = link.characteristics[Self.calibration] else { return }
            link.peripheral?.writeValue(MosProtocol.encode(c), for: ch, type: .withResponse)
        }
    }

    /// Drops the sensor of this side and looks for another one. Call it on `queue`. Refused while the sensors are recording.
    public func forget(_ side: Side) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !streaming, let link = links[side] else { return false }
        if let old = link.peripheral {
            old.delegate = nil
            // without Bluetooth there is no connection to end
            if let central, central.state == .poweredOn { central.cancelPeripheralConnection(old) }
        }
        pairing.forget(side)
        link.peripheral = nil
        link.characteristics = [:]
        link.restart()
        link.checked = false
        link.attempt = 0
        // the count goes on, so that nothing of the old sensor passes for a value of the next connection
        var info = SensorInfo()
        info.epoch = link.info.epoch
        link.info = info
        onInfo?(side, info)
        if central?.state == .poweredOn { onProblem?(nil) }      // it may have been about this sensor, otherwise it comes back with the next status
        searchAgain()
        return true
    }

    /// The forgotten sensor of this side may be paired again.
    public func readmit(_ side: Side) {
        queue.async { [self] in
            pairing.readmit(side)
            searchAgain()
        }
    }

    // MARK: internals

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
        write(.timeSync(MosClock.milliseconds), side)
    }

    /// The side a connected sensor is used for. nil for one that was forgotten and still reports something.
    private func side(of p: CBPeripheral) -> Side? {
        Side.allCases.first { links[$0]?.peripheral?.identifier == p.identifier }
    }

    private func adopt(_ p: CBPeripheral, side: Side) {
        links[side]?.peripheral = p
        links[side]?.info.identifier = p.identifier
        p.delegate = self
        pairing.pair(p.identifier, as: side)
    }

    private func connect(_ side: Side) {
        guard let central, central.state == .poweredOn, let p = links[side]?.peripheral else { return }
        if p.state == .connected {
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
        link.restart()
        link.checked = false
        link.info.connected = false
        link.characteristics = [:]
        onInfo?(side, link.info)
        let delay = Self.backoff[min(link.attempt, Self.backoff.count - 1)]
        link.attempt += 1
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.connect(side) }
    }
}

extension SensorManager: CBCentralManagerDelegate {
    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        for p in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            if let s = pairing.side(of: p.identifier, name: p.name) { adopt(p, side: s) }
        }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: onProblem?(nil)
        case .unauthorized: onProblem?("Bluetooth is not allowed for this app. Open Settings → Privacy & Security → Bluetooth.")
        case .poweredOff: onProblem?("Bluetooth is off.")
        default: return
        }
        guard central.state == .poweredOn else {
            for side in Side.allCases where links[side]?.info.connected == true {
                links[side]?.info.connected = false
                links[side]?.restart()
                links[side]?.checked = false
                links[side]?.characteristics = [:]
                if let info = links[side]?.info { onInfo?(side, info) }
            }
            return
        }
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
        guard side(of: peripheral) == nil, let s = pairing.side(of: peripheral.identifier, name: name ?? peripheral.name), links[s]?.peripheral == nil else { return }
        adopt(peripheral, side: s)
        connect(s)
        scanIfNeeded()
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard side(of: peripheral) != nil else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.discoverServices([Self.service])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if let s = side(of: peripheral) { lost(s) }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let s = side(of: peripheral) { lost(s) }
    }
}

extension SensorManager: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let side = side(of: peripheral), let link = links[side] else { return }
        for c in service.characteristics ?? [] {
            link.characteristics[c.uuid] = c
            if [Self.imu, Self.status].contains(c.uuid) { peripheral.setNotifyValue(true, for: c) }
            if [Self.status, Self.calibration].contains(c.uuid) { peripheral.readValue(for: c) }
        }
        guard service.uuid == Self.service else { return }
        link.attempt = 0
        if !link.info.connected { link.info.epoch += 1; link.info.timeGaps = 0; link.info.packets = 0 }
        link.info.connected = true
        onInfo?(side, link.info)
        syncTime(side)
        if streaming { write(.start, side) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, let side = side(of: peripheral), let link = links[side] else { return }
        switch characteristic.uuid {
        case Self.imu:
            guard link.checked, !link.info.imuError, let p = MosProtocol.decodeImu(data) else { return }
            let now = MosClock.now
            let samples = link.recovery.accept(link.clock.align(p, arrival: now))
            // both are reported with the next status
            if !samples.isEmpty { link.info.packets += 1 }
            if samples.first?.afterTimeGap == true { link.info.timeGaps += 1 }
            // a write without response can get lost, do not wait for the next regular one
            if link.clock.needsSync, now - link.syncedAt > 2 { syncTime(side) }
            packetArrival = now
            if !samples.isEmpty { onPacket?(side, data) }
            if !samples.isEmpty { onSamples?(samples, side) }
        case Self.status:
            guard let s = MosProtocol.decodeStatus(data) else { return }
            link.info.firmware = s.firmware
            link.info.temperature = s.temperature == -128 ? nil : s.temperature
            let power = BatterySnapshot(s, epoch: link.info.epoch, receivedAt: MosClock.now)
            link.info.power = side == s.side ? power : nil
            link.info.battery = link.info.power?.percent
            link.info.flashError = s.flashError
            link.checked = true
            link.info.imuError = s.imuError || side != s.side || !s.firmware.hasPrefix("2.")
            if side != s.side { onProblem?("The sensor reports a different side than the one it is paired as.") }
            onInfo?(side, link.info)
        case Self.calibration:
            if let c = MosProtocol.decodeCalibration(data) { onCalibration?(side, c) }
        default:
            break
        }
    }
}
#endif
