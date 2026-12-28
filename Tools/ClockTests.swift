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
        precondition(restored.rows.csv.contains(",\(Int(offset))\r\n"))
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
        print("Clock migration, deduplication, midnight grouping, per-ring storage, jitter and recalibration passed")
    }
}
#endif
