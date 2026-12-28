import Foundation
import CoreBluetooth

class Scan: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var manager: CBCentralManager!
    var device: CBPeripheral?
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { print("Bluetooth state", central.state.rawValue); return }
        print("Scanning")
        central.scanForPeripherals(withServices: nil)
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData ad: [String:Any], rssi RSSI: NSNumber) {
        let name = ad[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        if !name.isEmpty || !services.isEmpty { print(name, RSSI, services) }
        guard CommandLine.arguments.count == 2, name == CommandLine.arguments[1], !name.isEmpty else { return }
        device = peripheral
        peripheral.delegate = self
        central.stopScan()
        central.connect(peripheral)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            print(service.uuid.uuidString,c.uuid.uuidString,c.properties.rawValue)
            if ["2A19","2A24","2A26","2A29"].contains(c.uuid.uuidString), c.properties.contains(.read) { peripheral.readValue(for:c) }
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let d = c.value { print(c.uuid, c.uuid.uuidString == "2A19" ? String(describing: Array(d)) : String(decoding:d, as: UTF8.self)) }
    }
}
let scan = Scan()
scan.manager = CBCentralManager(delegate: scan, queue: nil)
RunLoop.main.run(until: Date().addingTimeInterval(15))
if let device = scan.device { scan.manager.cancelPeripheralConnection(device) }
