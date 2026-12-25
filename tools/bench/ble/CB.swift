@_exported import Foundation
public func clock_gettime_nsec_np(_ c: Int32) -> UInt64 { DispatchTime.now().uptimeNanoseconds }
public final class CBUUID: Hashable { let s: String; public init(string: String) { s = string.uppercased() }
 public static func ==(a: CBUUID, b: CBUUID) -> Bool { a.s == b.s }; public func hash(into h: inout Hasher) { h.combine(s) } }
public enum CBManagerState: Int { case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn }
public enum CBPeripheralState: Int { case disconnected, connecting, connected, disconnecting }
public enum CBCharacteristicWriteType: Int { case withResponse, withoutResponse }
public final class CBCharacteristic { public let uuid: CBUUID; public var value: Data?; public var isNotifying = false; public init(_ u: String) { uuid = CBUUID(string: u) } }
public final class CBService { public let uuid: CBUUID; public var characteristics: [CBCharacteristic]?; public init(_ u: String, _ c: [CBCharacteristic]) { uuid = CBUUID(string: u); characteristics = c } }
public protocol CBPeripheralDelegate: AnyObject {
 func peripheral(_ p: CBPeripheral, didDiscoverServices e: Error?)
 func peripheral(_ p: CBPeripheral, didModifyServices s: [CBService])
 func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?)
 func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?)
 func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?)
 func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) }
public final class CBPeripheral { public weak var delegate: CBPeripheralDelegate?; public let identifier: UUID; public var name: String?; public var state = CBPeripheralState.disconnected; public var services: [CBService]?
 public init(_ n: String?) { identifier = UUID(); name = n }
 public var looked = 0
 public var written: [(Data, CBUUID)] = [], reads: [CBUUID] = []
 public func maximumWriteValueLength(for: CBCharacteristicWriteType) -> Int { 512 }
 public func writeValue(_ d: Data, for c: CBCharacteristic, type: CBCharacteristicWriteType) { written.append((d, c.uuid)) }
 public func discoverServices(_ s: [CBUUID]?) { looked += 1 }
 public func discoverCharacteristics(_ c: [CBUUID]?, for: CBService) {}
 public func setNotifyValue(_ b: Bool, for: CBCharacteristic) {}
 public func readValue(for c: CBCharacteristic) { reads.append(c.uuid) } }
public protocol CBCentralManagerDelegate: AnyObject { }
public let CBCentralManagerOptionRestoreIdentifierKey = "r", CBCentralManagerRestoredStatePeripheralsKey = "p", CBAdvertisementDataLocalNameKey = "n"
public final class CBCentralManager { nonisolated(unsafe) public static var last: CBCentralManager!
 public init(delegate: CBCentralManagerDelegate?, queue: DispatchQueue?, options: [String: Any]? = nil) { Self.last = self }
 public var state = CBManagerState.poweredOn; public var known: [CBPeripheral] = []
 public var connects: [UUID] = [], cancels: [UUID] = [], scans = 0
 public func connect(_ p: CBPeripheral, options: [String: Any]? = nil) { connects.append(p.identifier) }
 public func cancelPeripheralConnection(_ p: CBPeripheral) { cancels.append(p.identifier) }
 public func scanForPeripherals(withServices: [CBUUID]?, options: [String: Any]? = nil) { scans += 1 }
 public func stopScan() {}
 public func retrievePeripherals(withIdentifiers i: [UUID]) -> [CBPeripheral] { known.filter { i.contains($0.identifier) } } }
