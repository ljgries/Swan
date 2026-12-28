import Foundation

#if TESTING
@main struct RecoveryTests {
    static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName:suite)
            try? files.removeItem(at:root)
        }
        let now = Date()
        let plan = TrackingPlan(id:UUID(),defaults:defaults)
        func next(_ enabled: Bool, after: Double = 1) -> TrackingTask? {
            plan.next(enabled:enabled,battery:80,now:now.addingTimeInterval(after))
        }
        precondition(next(false) == nil)
        plan.markSchedule(true,now:now)
        precondition(next(true) == .activity && next(false) == .schedule)
        plan.confirm(true)
        precondition(next(false) == .schedule)
        plan.markSchedule(false,now:now)
        precondition(next(false) == nil && next(true) == .schedule)
        plan.confirm(true) // Stale reply cannot cause repeated immediate retries.
        precondition(next(false) == nil && next(false,after:3600) == .schedule)
        plan.confirm(false)
        precondition(next(false) == nil && next(true) == .schedule)

        let store = Archive(id:UUID(),root:root)
        try store.save([Reading(steps:25)],offset:45)
        let radio = Radio(testArchive:store)
        precondition(radio.canRecord && radio.steps == 25)
        let backup = root.appendingPathComponent("backup")
        try files.moveItem(at:store.file,to:backup)
        try files.createDirectory(at:store.file,withIntermediateDirectories:false)
        radio.refresh()
        radio.receive(.activity(50,20,1))
        precondition(radio.archiveError != nil && radio.steps == 50)
        radio.eraseHistory()
        precondition(radio.archiveError != nil && radio.history.count == 2 && radio.steps == 50)
        try files.removeItem(at:store.file)
        try files.moveItem(at:backup,to:store.file)
        radio.retryArchive()
        let saved = try store.restore()
        precondition(radio.archiveError == nil && saved.rows.count == 2 && saved.rows.last?.steps == 50)
        let corrupt = Data("invalid".utf8)
        try corrupt.write(to:store.file)
        let blocked = Radio(testArchive:store)
        blocked.eraseHistory()
        blocked.refresh()
        blocked.togglePulse()
        blocked.retryArchive()
        let intact = try Data(contentsOf:store.file)
        precondition(!blocked.canRecord && !blocked.busy && blocked.archiveError != nil && intact == corrupt)
        try store.save(saved.rows,offset:saved.offset)
        blocked.retryArchive()
        precondition(blocked.canRecord && blocked.steps == 50 && blocked.archiveError == nil)
        blocked.eraseHistory()
        let cleared = try store.restore()
        precondition(cleared.rows.isEmpty && cleared.offset == 45 && blocked.steps == nil)
        print("Schedule reversal, failed saves, safe deletion, unreadable archive and recovery passed")
    }
}
#endif
