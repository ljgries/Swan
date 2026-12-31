import Foundation

@main struct Checks {
    static func main() {
        func frame(_ start: [UInt8]) -> Data {
            Data(start + Array(repeating: 0, count: 20 - start.count))
        }
        let commands: [(Request, [UInt8])] = [
            (.daily(6), [16, 6]), (.pulse, [20, 180]), (.stop, [21]),
            (.oxygen, [0x23, 2]), (.stopOxygen, [0x23]), (.sleep, [0x10]), (.history, [0x16])
        ]
        for (command, prefix) in commands { precondition(command.data == frame(prefix)) }
        let sample = Data([3,253,124,21,106,72,1,0,0,31,1,0,0,18,0,0,0,80,70,0])
        precondition(Packet(sample) == .activity(328,287,18))
        var summary = frame([0x13,253,124,21,106])
        summary[13] = 120
        precondition(Packet.movementMinutes(activity:sample,summary:summary) == 2)
        summary[13] = 121
        precondition(Packet.movementMinutes(activity:sample,summary:summary) == nil)
        summary[13] = 120
        summary[1] = 0
        precondition(Packet.movementMinutes(activity:sample,summary:summary) == nil)
        precondition(Packet.movementMinutes(activity:sample,summary:summary.dropLast()) == nil)
        precondition(Packet.candidateSleepSeconds(sample) == 18000)
        precondition(Packet.candidateSleepSeconds(sample.dropLast()) == nil)
        precondition(Packet.candidateSleepSeconds(frame([0x11])) == nil)
        precondition(Packet.candidateSleepSeconds(sample.prefix(17) + Data([255,255,255])) == nil)
        precondition(Packet(sample.dropLast()) == nil)
        precondition(Packet(sample + Data([0])) == nil)
        precondition(Packet(Request.pulse.data) == nil)
        precondition(Packet(frame([0x14, 0xbb, 0xec, 0x14, 0x6a, 80])) == .pulse(80))
        precondition(Packet(frame([0x27])) == .done)
        precondition(Packet(frame([0x0b, 55])) == .battery(55))
        precondition(Packet(frame([0x0b, 101])) == nil)
        precondition(Packet(Request.oxygen.data) == nil)
        precondition(Packet(frame([0x24])) == .oxygenProgress)
        precondition(Packet(frame([0x24, 0x5e, 0x77, 0x4d, 99, 5])) == .oxygen(99))
        precondition(Packet(frame([0x24, 0, 0, 0, 101])) == nil)
        precondition(Packet(Request.stopOxygen.data) == .oxygenStopped)
        precondition(Packet(frame([0x28])) == nil)

        let clock: [UInt8] = [0x98, 0x9a, 0x17, 0x6a]
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .current, year: 2026, month: 5, day: 28, hour: 1, minute: 30))!
        let stages: [UInt8] = [0x63, 0, 0x77] + Array(repeating: 0x28, count: 12)
        precondition(Packet(Data([0x11] + clock + stages)) == .sleep(date, stages))
        precondition(Packet(frame([0x11])) == nil)
        let stored: [UInt8] = [73, 0, 149] + Array(repeating: 0, count: 9)
        let chunk: [UInt8] = [0x16, 0xa0] + clock + [0x09, 0xab] + stored
        precondition(Packet(Data(chunk)) == .history(date, stored))
        precondition(Packet(frame([0x16, 0xff])) == .historyDone)
        precondition(Packet(frame([0x16, 0xaa])) == nil)
        precondition(Request.locate.data == frame([4, 10]))
        precondition(Packet(Request.locate.data) == .located)
        precondition(Packet(frame([4, 0])) == nil)
        for enabled in [true, false] {
            let schedule = Request.schedule(enabled).data
            precondition(schedule == frame([25, 0, 0, 23, 59, enabled ? 1 : 0, 30, 2]))
            precondition(Packet(schedule) == .scheduled(enabled))
        }
        precondition(Packet(frame([25, 0, 0, 23, 59, 1, 10, 2])) == nil)
        let instant = Date(timeIntervalSince1970: 0x6a15dc9e)
        let offset = UInt8(truncatingIfNeeded: TimeZone.current.secondsFromGMT(for: instant) / 3600)
        let sync = Request.clock(instant).data
        precondition(sync[5] == offset)
        var timestamp = sync
        timestamp[0] = 3
        precondition(Packet.activityDate(timestamp) == instant)
        precondition(Packet(frame([0x10] + clock + [1,2,3])) == .movement(date,6))
        precondition(Packet(frame([12,138,0,0,0,0,0,0,0,58,0,42,0])) == .firmware("003A002AV138"))
        precondition(Packet(sync) == .clockSet)
        var stream = HistoryTransfer()
        stream.accept(frame([0x16,0xf0,10,0,0,1,2]))
        stream.accept(frame([0x16,0xaa,1,10,0,0,1,2]))
        stream.accept(frame([0x16,0xa0,10,0,0,1,0]))
        var missing = stream
        let lastGroup = frame([0x16,0xaa,2,210,0,0,1,1])
        let lastChunk = frame([0x16,0xa0,210,0,0,1,0])
        missing.accept(lastGroup)
        missing.accept(lastChunk)
        precondition(!missing.complete)
        stream.accept(frame([0x16,0xa0,130,0,0,1,1]))
        stream.accept(lastGroup)
        precondition(!stream.complete)
        stream.accept(lastChunk)
        precondition(stream.complete && stream.completedGroups == 2)
        func dayTransfer(_ header:UInt32,_ first:UInt32) -> Bool {
            var check = HistoryTransfer()
            let a = withUnsafeBytes(of:header.littleEndian) { Array($0) }
            let b = withUnsafeBytes(of:first.littleEndian) { Array($0) }
            check.accept(frame([0x16,0xf0]+a+[1]))
            check.accept(frame([0x16,0xaa,1]+b+[1]))
            check.accept(frame([0x16,0xa0]+b+[0]))
            return check.complete
        }
        precondition(dayTransfer(86400,114000))
        precondition(!dayTransfer(86401,114000))
        precondition(!dayTransfer(86400,172800))
        precondition(!dayTransfer(86400,86399))
        precondition(!dayTransfer(0,300))
        print("Packet tests passed")
    }
}
