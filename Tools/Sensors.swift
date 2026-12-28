import CoreBluetooth
import Foundation

@main final class Sensors: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var manager: CBCentralManager!
    var ring: CBPeripheral?
    var write: CBCharacteristic?
    var started = false
    var done = false
    var stop: Request?
    var start = Date()
    var counts = [String:Int]()
    static func main() {
        let s = Sensors()
        s.manager = CBCentralManager(delegate:s, queue:nil)
        while !s.done && Date().timeIntervalSince(s.start) < (s.started ? 115 : 38) {
            RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        }
        if let stop = s.stop { s.send(stop) }
        RunLoop.main.run(until:Date().addingTimeInterval(1))
        if let ring = s.ring { s.manager.cancelPeripheralConnection(ring) }
        print(s.ring == nil ? "No matching ring found" : "Packets by characteristic and type: \(s.counts)")
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager) {
        guard central.state == .poweredOn else { print("Radio state",central.state.rawValue);return }
        let existing = central.retrieveConnectedPeripherals(withServices:[CBUUID(string:"56FF")])
        if let p = existing.first(where:{$0.name == "SMART_RING"}) { connect(p);return }
        central.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
    }
    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData ad:[String:Any],rssi RSSI:NSNumber) {
        guard (ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name) == "SMART_RING", ring == nil else { return }
        connect(p)
    }
    func connect(_ p:CBPeripheral) {
        manager.stopScan()
        ring = p
        p.delegate = self
        manager.connect(p)
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral) {
        print("Connected")
        p.discoverServices(nil)
    }
    func centralManager(_ central:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {
        print("Disconnected")
        done = true
        stop = nil
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        for s in p.services ?? [] { print("Service",s.uuid.uuidString);p.discoverCharacteristics(nil,for:s) }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        for c in s.characteristics ?? [] {
            let id = c.uuid.uuidString
            print(s.uuid.uuidString,id,c.properties.rawValue)
            if ["2A50","2A19","2A24","2A26","2A29"].contains(id),c.properties.contains(.read) {p.readValue(for:c)}
            if s.uuid.uuidString == "56FF",id == "33F3",c.properties.contains(.write) { write = c }
            if ["33F4","FF14","2A37","2A5B","2A5F","2A63","2A5E"].contains(id),c.properties.contains(.notify) {
                p.setNotifyValue(true,for:c)
            }
        }
    }
    func send(_ request:Request) {
        guard let write else {return}
        print("Request",request)
        ring?.writeValue(request.data,for:write,type:.withResponse)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        print("Subscription",c.uuid.uuidString,c.isNotifying)
        guard c.uuid.uuidString == "33F4", c.service?.uuid.uuidString == "56FF", c.isNotifying, write != nil, !started else {return}
        started = true
        start = Date()
        if CommandLine.arguments.contains("--inventory") {
            DispatchQueue.main.asyncAfter(deadline:.now()+2){ p.setNotifyValue(false,for:c) }
            DispatchQueue.main.asyncAfter(deadline:.now()+3){ p.setNotifyValue(true,for:c) }
            for d in 0...6 {
                DispatchQueue.main.asyncAfter(deadline:.now()+Double(6+d*4)){self.send(.daily(UInt8(6-d)))}
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+35){ self.send(.history) }
            DispatchQueue.main.asyncAfter(deadline:.now()+42){ self.done = true }
            return
        }
        if CommandLine.arguments.contains("--retry") {
            send(.sleep)
            DispatchQueue.main.asyncAfter(deadline:.now()+8){ self.stop = .stopOxygen; self.send(.oxygen) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+2){self.stop = .stop;self.send(.pulse)}
        DispatchQueue.main.asyncAfter(deadline:.now()+42){self.send(.stop);self.stop = nil}
        DispatchQueue.main.asyncAfter(deadline:.now()+45){self.stop = .stopOxygen;self.send(.oxygen)}
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        if let error { print(error.localizedDescription) }
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        guard let data = c.value, error == nil, let first = data.first else {return}
        let id = c.uuid.uuidString
        if ["2A24","2A26","2A29"].contains(id) {print(id,String(decoding:data,as:UTF8.self));return}
        if id == "2A50" { print("PnP ID",data.map {String(format:"%02x",$0)}.joined());return }
        if id == "2A19" { print("Battery",first);return }
        let key = id + String(format:"/%02x",first)
        counts[key,default:0] += 1
        if counts[key]! <= 6 && [0x03,0x10,0x11,0x14,0x16,0x24].contains(first) {print(String(format:"%.3f",Date().timeIntervalSince(start)),key,data.count,data.map{String(format:"%02x",$0)}.joined())}
        if id == "2A37" {print("RR flag",first & 16 != 0)}
        if id == "33F4",case .oxygen = Packet(data), stop == .stopOxygen {print("Oxygen",Packet(data)!, "HR",data[1],"additional fields",data[5],data[6],data[8]);done = true}
    }
}
