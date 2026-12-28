import Foundation

@main struct TrendTests {
    static func main() {
        let cal = Calendar.current
        for month in [1,3,11] {
            let now = cal.date(from:DateComponents(year:2026,month:month,day:14,hour:17))!
            let today = cal.startOfDay(for:now)
            func day(_ n:Int) -> Date { cal.date(byAdding:.day,value:n,to:today)! }
            func chart(_ rows:[Reading], _ length:Int, _ sleep:Bool = false) -> DailySeries {
                DailySeries(rows,count:length,ending:now,nightly:sleep,steps:!sleep,
                            value:{ sleep ? $0.sleepMinutes : $0.steps })
            }
            let data = [Reading(date:day(-30),steps:999),Reading(date:day(-29),steps:44),
                        Reading(date:day(-6),steps:0),Reading(date:day(-3),steps:101),
                        Reading(date:day(-3),bucketSteps:80),Reading(date:day(-3).addingTimeInterval(900),bucketSteps:50),
                        Reading(date:now,steps:72),Reading(date:today,steps:42),
                        Reading(date:now.addingTimeInterval(60),steps:999)]
            let week = chart(data,7), all = chart(data,30)
            precondition(all.dates.first == day(-29) && all.dates.last == today && all.values.first! == 44)
            precondition(Set(all.dates).count == 30 && all.dates.allSatisfy { cal.startOfDay(for:$0) == $0 })
            precondition(week.values == [0,nil,nil,130,nil,nil,72] && all.values.suffix(7).elementsEqual(week.values))
            precondition(chart([],30).values.compactMap{$0}.isEmpty)
            let imported = [Reading(date:today,bucketSteps:31),Reading(date:now,bucketSteps:60)]
            precondition(DailySeries.stepsToday(imported,now:now).values == [31,91])
            precondition(DailySeries.stepsToday(imported+data,now:now).values == [42,91])
            precondition(chart(imported+data,7).values.last! == 91)
            let sleep = [Reading(date:day(-6).addingTimeInterval(-3600),lightMinutes:30,deepMinutes:10),
                         Reading(date:day(-6),lightMinutes:6,deepMinutes:8),
                         Reading(date:now,lightMinutes:24,deepMinutes:31)]
            precondition(chart(Array(sleep.prefix(2)),7,true).values == [54,nil,nil,nil,nil,nil,nil])
            precondition(chart(sleep,7,true).values == [nil,nil,nil,nil,nil,nil,55])
            precondition(chart(sleep,1,true).values == [55])
        }
        print("Calendar bounds, DST, gaps, zeros, step counters, future exclusion and overnight sleep passed")
    }
}
