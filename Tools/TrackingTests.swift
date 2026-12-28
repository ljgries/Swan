import Foundation

@main struct TrackingTests {
    static func main() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let plan = TrackingPlan(id:UUID(),defaults:defaults)
        let base = Date()
        func due(_ seconds:Double, battery:Int = 60) -> TrackingTask? {
            plan.next(enabled:true,battery:battery,now:base.addingTimeInterval(seconds))
        }
        precondition(due(0) == .schedule)
        plan.mark(.schedule,now:base)
        plan.confirm(true)
        for task in [TrackingTask.activity,.week,.stored] {
            precondition(due(0) == task)
            plan.mark(task,now:base)
        }
        precondition(due(0,battery:10) == nil)
        precondition(due(0) == .oxygen)
        plan.mark(.oxygen,now:base)
        precondition(due(0) == .pulse)
        plan.mark(.pulse,now:base)
        precondition(due(299) == nil && due(300) == .activity)
        for elapsed in stride(from:300,through:86400,by:300) {
            var jobs = Set<TrackingTask>()
            while let next = due(Double(elapsed)) {
                precondition(jobs.insert(next).inserted)
                plan.mark(next,now:base.addingTimeInterval(Double(elapsed)))
            }
            precondition(jobs.contains(.pulse) == (elapsed % 1800 == 0))
            precondition(jobs.contains(.oxygen) == (elapsed % 14400 == 0))
            precondition(jobs.contains(.sleep) == (elapsed % 10800 == 0 && elapsed < 86400))
            precondition(jobs.contains(.stored) == (elapsed % 43200 == 0))
            precondition(jobs.contains(.week) == (elapsed == 86400))
        }
        precondition(TrackingPlan(id:UUID(),defaults:defaults).next(enabled:true,battery:80) == .schedule)
        plan.confirm(false)
        precondition(plan.next(enabled:false,battery:80) == nil)
        print("24-hour schedule, deduplication, low battery, disable and per-ring isolation passed")
    }
}
