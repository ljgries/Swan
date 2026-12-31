import Foundation

#if TESTING
@main struct ClockTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Archive(id: UUID(), root: root)
        let other = Archive(id: UUID(), root: root)
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date())
        let now = midnight.addingTimeInterval(5 * 3600)
        let offset: TimeInterval = 804 * 86400 + 1727
        let ring = now.addingTimeInterval(-offset)
        let stamp = midnight.addingTimeInterval(-offset - 900)
        let block = Reading(date: stamp, lightMinutes: 10, deepMinutes: 5)
        let bucket = Reading(date: stamp, bucketSteps: 82)
        let local = Reading(date: now, pulse: 77)
        let recent = Reading(date: now, bucketSteps: 0, ringFrame: Data(repeating: 0, count: 20))
        let stale = recent.corrected(by: offset)
        var collision = [stale]
        collision.mergeRingRecords([recent.corrected(by: 1)], now: now)
        precondition(collision.count == 1 && collision[0].date == now.addingTimeInterval(1))
        var repaired = StoredHistory(rows: [stale, block.corrected(by: offset)], offset: 1)
        repaired.repairFutureImports(now: now)
        precondition(repaired.rows.first?.date == midnight.addingTimeInterval(-900))
        precondition(repaired.rows.last?.date == now.addingTimeInterval(1))
        precondition(repaired.rows.last?.ringFrame == recent.ringFrame)
        let rows = [block, bucket, local]
        try FileManager.default.createDirectory(at: archive.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(rows).write(to: archive.file)
        let legacy = try archive.restore()
        precondition(legacy.offset == nil && legacy.rows.count == 3)
        var migrated = legacy.rows.map { $0.corrected(by: offset) }
        precondition(migrated[0].date == midnight.addingTimeInterval(-900))
        precondition(migrated[0].night == midnight)
        precondition(migrated[1].originalRingDate == stamp)
        precondition(migrated[2].date == now && migrated[2].originalRingDate == nil)
        precondition(migrated[0].corrected(by: offset).date == migrated[0].date)
        migrated.mergeRingRecords([block.corrected(by: offset), bucket.corrected(by: offset)])
        precondition(migrated.count == 3)
        let week = Week(migrated, now: now)
        precondition(week.minutes[midnight] == 15 && week.movement.values.reduce(0,+) == 82)
        try archive.save(migrated, offset: offset)
        let restored = try archive.restore()
        let separate = try other.restore()
        precondition(restored.offset == offset && restored.rows.csv == migrated.csv)
        let lines = restored.rows.csv.components(separatedBy:"\r\n")
        let offsetIndex = lines[0].components(separatedBy:",").firstIndex(of:"offset_seconds")!
        let offsets = lines.dropFirst().filter { !$0.isEmpty }.map { $0.components(separatedBy:",")[offsetIndex] }
        precondition(offsets.filter { $0 == String(Int(offset)) }.count == 2)
        precondition(separate.offset == nil && separate.rows.isEmpty)

        let radio = Radio(testArchive: other)
        radio.importRawHistory()
        radio.receive(.history(stamp, [1, 2]))
        radio.receive(.historyDone)
        precondition(radio.ringOffset == nil && radio.history.first?.date == stamp)
        radio.calibrate(ring:ring, now:now)
        precondition(radio.ringOffset == offset)
        precondition(radio.history.first?.date == midnight.addingTimeInterval(-900))
        radio.calibrate(ring:ring, now:now.addingTimeInterval(3))
        precondition(radio.ringOffset == offset)
        radio.calibrate(ring:now.addingTimeInterval(600), now:now)
        precondition(radio.ringOffset == -600)
        precondition(radio.history.first?.date == midnight.addingTimeInterval(-900))
        radio.importRawHistory()
        radio.receive(.history(stamp,[2,3]))
        radio.receive(.historyDone)
        precondition(radio.history.count == 1 && radio.history.first?.date == midnight.addingTimeInterval(-900))
        precondition(radio.history.first?.raw == [2,3])
        let state = try other.restore()
        precondition(state.offset == -600 && state.rows.count == 1)
        let sampleStore = Archive(id:UUID(),root:root)
        let sensor = Radio(testArchive:sampleStore)
        var live = Request.clock(Date()).data
        live[0] = 3
        live[5] = 22
        var summary = live
        summary[0] = 0x13
        summary[13] = 60
        var wrong = summary
        wrong[1] ^= 1
        sensor.refresh()
        sensor.receiveFrame(live)
        sensor.receiveFrame(wrong)
        sensor.receiveFrame(summary.dropLast())
        precondition(sensor.history.count == 1 && sensor.history[0].activitySummary == nil)
        sensor.receiveFrame(summary)
        sensor.receiveFrame(summary)
        let saved = try sampleStore.restore()
        precondition(saved.rows.count == 1 && saved.rows[0].activitySummary == summary)
        precondition(saved.rows[0].ringFrame == live && saved.rows[0].steps == 22)
        precondition(sensor.chartHistory.count == 1 && sensor.rawCount == 0)
        precondition(sensor.csv.contains(summary.map{String(format:"%02x",$0)}.joined()))
        sensor.refresh()
        sensor.receiveFrame(live)
        sensor.receiveFrame(live)
        sensor.receiveFrame(summary)
        precondition(sensor.history.count == 2 && sensor.history.last?.activitySummary == nil)
        sensor.eraseHistory()
        sensor.receiveFrame(summary)
        let empty = try sampleStore.restore()
        precondition(empty.rows.isEmpty)
        print("Clock migration, deduplication, midnight grouping, per-ring storage, jitter and recalibration passed")
    }
}
#endif
