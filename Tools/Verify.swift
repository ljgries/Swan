import Foundation
import CoreBluetooth
@main struct Verify {
    static func main() {
        let radio = Radio()
        radio.scan()
        let end = Date().addingTimeInterval(75)
        var connected = false, requested = false
        var status = ""
        while Date() < end {
            RunLoop.main.run(until:Date().addingTimeInterval(0.1))
            if status != radio.status { status = radio.status; print(status) }
            if !connected, let p = radio.found.first(where: { $0.name == "SMART_RING" }) {
                connected = true
                radio.connect(p)
            }
            if radio.ready && !radio.busy && !requested && radio.synced != nil {
                requested = true
                if CommandLine.arguments.contains("--week") { radio.importWeek() }
                else { radio.refresh() }
            }
            if requested && !radio.busy { break }
        }
        print("Battery",radio.battery as Any,"steps",radio.steps as Any,"distance",radio.distance as Any,"kcal",radio.calories as Any)
        print("Firmware",radio.firmware as Any,"ring time",radio.ringDate as Any,"step blocks",radio.history.compactMap(\.bucketSteps).count)
        radio.disconnect()
    }
}
