import Foundation

@main struct OxygenTraceTests {
    static func main() throws {
        var trace = OxygenTrace()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var frame = Data(repeating: 0, count: 20)
        trace.record(frame)
        frame[0] = 0x24
        trace.record(frame.dropLast())
        frame[4] = 98
        trace.record(frame)
        precondition(trace.frames.isEmpty)
        let final = frame
        frame[4] = 0
        for n in 0..<100 {
            frame[1] = UInt8(n)
            trace.record(frame, at: date.addingTimeInterval(Double(n)/10))
        }
        precondition(trace.frames.count == 96 && trace.frames.first?.data[1] == 4)
        let sample = Reading(date:date.addingTimeInterval(10),oxygen:98,ringFrame:final,oxygenProgress:trace.frames)
        let archive = try JSONEncoder().encode([Reading(date:date), sample])
        let rows = try JSONDecoder().decode([Reading].self, from:archive)
        precondition(rows[0].oxygenProgress == nil && rows[1].oxygenProgress?.last?.data == frame)
        precondition(rows[1].ringFrame == final && rows[1].oxygen == 98)
        let lines = rows.csv.components(separatedBy:"\r\n").filter { !$0.isEmpty }
        precondition(lines.count == 3 && lines.allSatisfy { $0.components(separatedBy:",").count == 19 })
        precondition(lines[2].contains("2023-11-14T22:13:20.400Z=2404") && lines[2].split(separator:"|").count == 96)
        print("Passed progress filtering, retention, archive compatibility and CSV checks")
    }
}
