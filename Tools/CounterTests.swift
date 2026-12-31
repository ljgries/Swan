import Foundation
@main struct CounterTests {
    static func main() {
        let day = Calendar.current.startOfDay(for:Date())
        func sample(_ time:Double,_ steps:Int,_ kcal:Int) -> Reading {
            Reading(date:day.addingTimeInterval(time*3600),steps:steps,distance:steps*7/8,calories:kcal)
        }
        let rows = [sample(-8,1100,60),sample(-7,0,0),sample(-1,900,49),sample(1,900,49),
                    sample(16,1600,88),sample(17,18,0),sample(18,200,11),sample(19,198,10),sample(25,60,3)]
        let chart = rows.localCounters()
        precondition(chart.compactMap(\.calories) == [60,60,109,0,39,39,50,50,3])
        precondition(chart.compactMap(\.steps) == [1100,1100,2000,0,700,718,900,900,60])
        precondition(rows[5].calories == 0)
        func live(_ hour:Double,_ steps:Int,_ deviceHour:Int) -> Reading {
            var row = sample(hour,steps,steps/20)
            var timestamp = UInt32(86400 + deviceHour*3600).littleEndian
            row.ringFrame = Data([3]) + withUnsafeBytes(of:&timestamp) { Data($0) } + Data(repeating:0,count:15)
            return row
        }
        let late = [live(-1,980,20),live(2,980,23),live(4,0,24),live(9,120,29)]
        let adjusted = late.localCounters()
        precondition(adjusted.compactMap(\.steps) == [980,0,0,120])
        precondition(adjusted.compactMap(\.calories) == [49,0,0,6])
        precondition([live(-1,100,23),live(2,100,26)].localCounters().last?.steps == 100)
        let sparse = [live(-1,993,19),live(2,993,22),live(12,369,32)]
        precondition(sparse.localCounters().compactMap(\.steps) == [993,0,369])
        precondition([live(2,100,22),live(7,190,27)].localCounters().last?.steps == 290)
        precondition([live(2,100,22),live(7,190,34)].localCounters().last?.steps == 190)
        print("Counter reset, rollover and correction checks passed")
    }
}
