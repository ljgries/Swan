import Foundation
@main struct Integration {
    static func main() throws {
        let store = Archive(id:UUID(), root:FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at:store.file) }
        let radio = Radio(testArchive:store)
        radio.receive(.battery(84))
        radio.refresh()
        radio.receive(.activity(4200,3000,185))
        precondition(!radio.busy && radio.steps == 4200 && radio.history.first?.battery == 84)
        radio.togglePulse()
        radio.toggleOxygen()
        radio.receive(.oxygen(80))
        precondition(!radio.measuringOxygen && radio.oxygen == nil)
        radio.receive(.pulse(72))
        radio.receive(.done)
        radio.toggleOxygen()
        radio.receive(.oxygenProgress)
        precondition(radio.measuringOxygen)
        radio.receiveFrame(Data([0x24,72,0,0,97,6,50,0,81]+Array(repeating:0,count:11)))
        precondition(radio.history.last?.reportedHRV == 81 && radio.history.last?.stress == 50 && radio.history.last?.fatigue == 6)
        precondition(!radio.busy && radio.oxygen == 97 && radio.pulse == 72)
        let date = Calendar.current.startOfDay(for:Date())
        for _ in 0..<2 {
            radio.refreshSleep()
            radio.receive(.sleep(date.addingTimeInterval(-900),Array(repeating:40,count:15)))
            RunLoop.main.run(until:Date().addingTimeInterval(4.2))
            precondition(radio.busy)
            radio.receive(.sleep(date,[99,99,0,1,40]))
            radio.receive(.sleep(date.addingTimeInterval(-86400),[40]))
            radio.receive(.sleep(date.addingTimeInterval(900),[0,0]))
            RunLoop.main.run(until:Date().addingTimeInterval(4.2))
            precondition(radio.sleepMinutes == 18 && radio.deepMinutes == 2 && radio.sleepDate == date)
            radio.importRawHistory()
            radio.receive(.history(date,[1,2,3]))
            radio.receive(.historyDone)
            precondition(radio.rawCount == 1 && radio.history.count == 7)
        }
        let days = Week([]).days
        var rows = days.map { Reading(date:$0,lightMinutes:300,deepMinutes:120) }
        precondition(Week(rows).shortfall(goal:480) == 420)
        rows.removeFirst()
        precondition(Week(rows).shortfall(goal:480) == nil && Week(rows).average == 420)
        let blocks = [Reading(date:date,bucketSteps:42), Reading(date:date.addingTimeInterval(-900),bucketSteps:15)]
        rows.mergeRingRecords(blocks)
        rows.mergeRingRecords(blocks)
        rows.append(Reading(date:date,steps:40))
        precondition(Week(rows).movement[date] == 42)
        let loaded = try store.load()
        precondition(loaded.csv == radio.csv && loaded.csv.contains("010203"))
        radio.eraseHistory()
        let empty = try store.load()
        precondition(empty.isEmpty && radio.steps == nil && radio.sleepMinutes == nil)
        print("Activity, pulse, oxygen, sleep grouping, deduplication, storage, export and deletion passed")
    }
}
