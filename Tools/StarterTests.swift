import Foundation

@main struct StarterTests {
    static func main() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding:.day,value:-1,to:today)!
        let empty = [Reading]().withStarterWeek(endingBefore:today)
        precondition(empty.count == 7 && empty.allSatisfy { $0.sleepMinutes == nil } && empty.allSatisfy { $0.date < today })
        precondition(Set(empty.map { cal.startOfDay(for:$0.date) }).count == 7)
        let partial = [Reading(date:today,lightMinutes:15,deepMinutes:0)].withStarterWeek(endingBefore:today)
        let mixed = Week(partial,now:today)
        precondition(mixed.minutes.count == 1 && mixed.shortfall(goal:480) == nil)
        precondition(partial.filter { $0.starter != true }.count == 1)
        let real = [Reading(date:yesterday, pulse:82, bucketSteps:210),
                    Reading(date:yesterday,lightMinutes:279,deepMinutes:45),
                    Reading(date:today,steps:52)]
        let csv = real.csv
        let combined = real.withStarterWeek(endingBefore:today)
        let week = Week(combined)
        precondition(week.movement[yesterday] == 210 && week.movement[today] == 52)
        precondition(week.minutes[yesterday] == 324 && week.minutes[today] == nil)
        precondition(combined.filter { $0.date >= yesterday }.compactMap(\.pulse) == [82])
        precondition(real.csv == csv)
        let later = cal.date(byAdding:.day,value:30,to:today)!
        precondition(real.withStarterWeek(endingBefore:today,now:later).csv == csv)
        print("Starter dates, real precedence, sleep, CSV and expiration passed")
    }
}
