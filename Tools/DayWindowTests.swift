import Foundation

@main struct DayWindowTests {
    static func main() {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(identifier:"America/New_York")!
        for (month,day,hours) in [(3,8,23),(6,12,24),(11,1,25)] {
            let start=cal.date(from:DateComponents(year:2026,month:month,day:day))!
            let axis=LocalDayAxis(start.addingTimeInterval(38000),calendar:cal)
            precondition(axis.span.duration==Double(hours*3600))
            precondition(axis.tick(0)==start && axis.tick(4)==axis.span.end)
            precondition(axis.fraction(axis.tick(1))==0.25)
            precondition(axis.fraction(start.addingTimeInterval(600))<0.01)
        }
        let now=Date()
        let today=Calendar.current.startOfDay(for:now)
        let yesterday=Calendar.current.date(byAdding:.day,value:-1,to:today)!
        var rows=[Reading(date:yesterday.addingTimeInterval(-900),lightMinutes:10,deepMinutes:5),
                  Reading(date:yesterday.addingTimeInterval(60),lightMinutes:12,deepMinutes:3),
                  Reading(date:today,lightMinutes:100,deepMinutes:30,starter:true),
                  Reading(date:now.addingTimeInterval(3600),lightMinutes:1,deepMinutes:0)]
        let saved=SleepNight.lastRecorded(rows,now:now)
        precondition(saved?.morning==yesterday && saved?.minutes==30)
        rows.append(Reading(date:today,lightMinutes:5,deepMinutes:10))
        precondition(SleepNight.lastRecorded(rows,now:now)?.minutes==15)
        precondition(SleepNight.lastRecorded([],now:now)==nil)
        print("Local day spans and prior-night fallback passed")
    }
}
