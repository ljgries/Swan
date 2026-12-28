import Foundation
@main struct NightTests {
    static func main() {
        let cal = Calendar.current
        for (year,month,day) in [(2026,12,28),(2027,1,1),(2026,3,8),(2026,11,1),(2028,3,1)] {
            let midnight = cal.date(from:DateComponents(year:year,month:month,day:day))!
            let previous = cal.date(byAdding:.day,value:-1,to:midnight)!
            let morning = cal.date(bySettingHour:8,minute:0,second:0,of:midnight)!
            let evening = midnight.addingTimeInterval(-3600)
            var history = [Reading]()
            // Exactly one 15-minute block per interval, including repeated fall-back times.
            for t in stride(from:evening.timeIntervalSince1970,to:morning.timeIntervalSince1970,by:900) {
                history.append(Reading(date:Date(timeIntervalSince1970:t),lightMinutes:10,deepMinutes:5))
            }
            let count = history.count
            let mins = Int(morning.timeIntervalSince(evening))/60
            history.mergeRingRecords(history)
            precondition(history.count == count)
            func nights(_ n:Int,_ until:Date) -> DailySeries {
                DailySeries(history,count:n,ending:until,nightly:true,steps:false,value:{ $0.sleepMinutes })
            }
            precondition(SleepNight.evening(midnight) == previous)
            precondition(nights(1,midnight.addingTimeInterval(-1)).dates == [midnight])
            precondition(nights(1,midnight.addingTimeInterval(-1)).values == [60])
            precondition(nights(1,midnight).values == [75])
            for n in [1,7,30] {
                let summary = nights(n,morning)
                precondition(summary.dates.last == midnight && summary.values.compactMap{$0} == [mins])
            }
            let stages = SleepNight.stages(history,morning:midnight,now:morning)!
            precondition(stages.light == 10*count && stages.deep == 5*count)
            let week = Week(history,now:evening.addingTimeInterval(1800))
            precondition(week.nights.last == midnight && week.days.last == previous)
            precondition(week.minutes[midnight] == 45)
            precondition(Week(history,now:morning).minutes[midnight] == mins)
            print(SleepNight.label(midnight),mins)
        }
    }
}
