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
            let afternoon = Reading(date:previous.addingTimeInterval(15*3600),lightMinutes:15,deepMinutes:0)
            let withAfternoon = [afternoon] + history
            let separated = SleepNight.separateAfternoon(withAfternoon,now:morning)
            precondition(separated.map(\.id) == history.map(\.id))
            precondition(SleepNight.separateAfternoon([afternoon],now:morning).count == 1)
            precondition(SleepNight.separateAfternoon(withAfternoon,now:evening).count == withAfternoon.count)
            let count = history.count
            precondition(SleepNight.gaps(history,morning:midnight,now:morning).isEmpty)
            var partial = Array(history.dropFirst().dropLast())
            let omitted = partial.remove(at:4)
            var synthetic = omitted
            synthetic.starter = true
            partial.append(synthetic)
            let gaps = SleepNight.gaps(partial.reversed(),morning:midnight,now:morning)
            precondition(gaps == [DateInterval(start:omitted.date,duration:900)])
            precondition(SleepNight.gaps(partial,morning:midnight,now:omitted.date).isEmpty)
            let later = Reading(date:morning.addingTimeInterval(7200),lightMinutes:15,deepMinutes:0)
            let laterEnd = later.date.addingTimeInterval(900)
            let full = history + [later]
            let ranges = SleepNight.recordingWindows(full.reversed(),morning:midnight,now:laterEnd)
            precondition(ranges.count == 2 && ranges[0].span.end == morning)
            precondition(ranges[1].span == DateInterval(start:later.date,duration:900))
            precondition(ranges.allSatisfy { $0.gaps.isEmpty })
            precondition(SleepNight.gaps(partial+[later],morning:midnight,now:laterEnd)==gaps)
            precondition(SleepNight.stages(full,morning:midnight,now:laterEnd)?.light == 10*count+15)
            var earlier = later
            earlier.date = later.date.addingTimeInterval(-900)
            precondition(SleepNight.gaps(history+[earlier],morning:midnight,now:laterEnd).first?.duration == 6300)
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
