import Foundation

@main struct SwanTimeTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT:0)!
        for minute in 0..<1440 {
            let date = Date(timeIntervalSince1970:Double(minute * 60))
            let pose = SwanTime(date, calendar:calendar)
            precondition(pose.hour == Double(minute % 720) / 2)
            precondition(pose.minute == Double(minute % 60) * 6)
        }
        calendar.timeZone = TimeZone(secondsFromGMT:19800)!
        let local = SwanTime(Date(timeIntervalSince1970:30),calendar:calendar)
        precondition(local.hour == 165.25 && local.minute == 183)
        print("Swan clock tests passed")
    }
}
