import Foundation

// Wire format reference: https://github.com/saksham2001/Smart-Ring-Protocol/blob/main/Protocol.md
enum Packet: Equatable {
    case activity(Int, Int, Int)
    case pulse(Int)
    case done
    case battery(Int)
    case oxygen(Int)
    case oxygenProgress
    case oxygenStopped
    case movement(Date, Int)
    case firmware(String)
    case sleep(Date, [UInt8])
    case history(Date, [UInt8])
    case historyDone
    case located
    case scheduled(Bool)
    case clockSet

    init?(_ data: Data) {
        guard data.count == 20 else { return nil }
        let b = Array(data)
        func number(_ offset: Int) -> Int {
            b[offset..<offset+4].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        switch b[0] {
        case 0x01 where number(1) > 0 && b[6...].allSatisfy({ $0 == 0 }): self = .clockSet
        case 0x03: self = .activity(number(5), number(9), number(13))
        case 0x04 where data == Request.locate.data: self = .located
        case 0x0b where b[1] <= 100: self = .battery(Int(b[1]))
        case 0x0c:
            let build = Int(b[1]) + 256 * Int(b[2])
            let family = Int(b[9]) + 256 * Int(b[10])
            let model = Int(b[11]) + 256 * Int(b[12])
            self = .firmware(String(format:"%04X%04XV%d",family,model,build))
        case 0x10:
            guard let date = Self.localTime(number(1)) else { return nil }
            self = .movement(date,b[5...].reduce(0){ $0 + Int($1) })
        case 0x11:
            guard let date = Self.localTime(number(1)) else { return nil }
            // 15 slots. Identical codes throughout a block may be one repeated estimate.
            self = .sleep(date, Array(b[5...]))
        case 0x14 where (1...254).contains(b[5]): self = .pulse(Int(b[5]))
        case 0x16 where b[1] == 0xa0:
            guard let date = Self.localTime(number(2)) else { return nil }
            // Leave the sample type and cadence unspecified until verified.
            self = .history(date, Array(b[8...]))
        case 0x16 where b[1] == 0xff: self = .historyDone
        case 0x19 where data == Request.schedule(b[5] == 1).data: self = .scheduled(b[5] == 1)
        case 0x23 where b[1] == 0: self = .oxygenStopped
        case 0x24 where b[4] == 0: self = .oxygenProgress
        case 0x24 where b[4] <= 100: self = .oxygen(Int(b[4]))
        case 0x27: self = .done
        default: return nil
        }
    }

    // These records use Unix-shaped local wall time. Reconstruct the clock
    // components in the phone's zone, including the offset at the record date.
    static func activityDate(_ data: Data) -> Date? {
        let bytes = Array(data)
        guard bytes.count == 20, bytes[0] == 3 else { return nil }
        return localTime(bytes[1...4].reversed().reduce(0) { ($0 << 8) | Int($1) })
    }

    // Seconds in completed batches on the ring's clock. Never add to the step count.
    static func movementMinutes(activity:Data, summary:Data) -> Int? {
        guard activity.count == 20, activity.first == 3, activityDate(activity) != nil,
              summary.count == 20, summary.first == 0x13,
              activity.dropFirst().prefix(4) == summary.dropFirst().prefix(4) else { return nil }
        let bytes = Array(summary)
        let seconds = bytes[13...16].reversed().reduce(0) { $0 * 256 + Int($1) }
        let elapsed = bytes[1...4].reversed().reduce(0) { $0 * 256 + Int($1) } % 86400
        guard seconds % 60 == 0, seconds <= elapsed else { return nil }
        return seconds / 60
    }

    // Provisional on 003A002AV138. Never add this aggregate to the sleep blocks.
    static func candidateSleepSeconds(_ data:Data) -> Int? {
        guard data.count == 20, data.first == 3 else { return nil }
        let seconds = data.suffix(3).reversed().reduce(0) { ($0 << 8) | Int($1) }
        return seconds <= 86400 ? seconds : nil
    }

    private static func localTime(_ seconds: Int) -> Date? {
        guard seconds != 0, seconds != Int(UInt32.max) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let clock = utc.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                       from: Date(timeIntervalSince1970: TimeInterval(seconds)))
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        return local.date(from: clock)
    }
}

enum Request: Equatable {
    case pulse, stop, oxygen, stopOxygen, sleep, history
    case daily(UInt8)
    case locate, schedule(Bool), clock(Date)
    var data: Data {
        let bytes: [UInt8]
        switch self {
        case .daily(let offset): bytes = [0x10, min(6, offset)]
        case .pulse: bytes = [0x14, 0xb4]
        case .stop: bytes = [0x15]
        case .oxygen: bytes = [0x23, 2]
        case .stopOxygen: bytes = [0x23, 0]
        case .sleep: bytes = [0x10]
        case .history: bytes = [0x16]
        case .locate: bytes = [0x04, 0x0a]
        case .schedule(let enabled):
            // All day, one reading every 30 minutes.
            bytes = [0x19, 0, 0, 23, 59, enabled ? 1 : 0, 30, 2]
        case .clock(let date):
            // Signed whole hours only. The UI should block fractional offsets.
            let hours = TimeZone.current.secondsFromGMT(for: date) / 3600
            let timestamp = UInt32(clamping: Int(date.timeIntervalSince1970) + TimeZone.current.secondsFromGMT(for: date))
            let timeBytes = (0..<4).map { UInt8(truncatingIfNeeded: timestamp >> (8 * $0)) }
            bytes = [0x01] + timeBytes + [UInt8(bitPattern: Int8(hours))]
        }
        return Data(bytes + Array(repeating: 0, count: 20 - bytes.count))
    }
}

// Observed on 003A002AV138. Verify a complete ordered transfer even when
// the optional FF terminator is absent. Other layouts keep the timeout path.
struct HistoryTransfer {
    private(set) var groupCount = 0
    private(set) var completedGroups = 0
    private var remaining = 0
    private var index = 0
    private var start = 0
    private var midnight: Int?
    private var valid = true
    var complete: Bool { valid && groupCount > 0 && groupCount == completedGroups && remaining == 0 }

    mutating func accept(_ data:Data) {
        guard data.count == 20, data.first == 0x16, valid else { return }
        let bytes = Array(data)
        func stamp(_ position:Int) -> Int {
            bytes[position..<position+4].reversed().reduce(0) { $0*256+Int($1) }
        }
        switch bytes[1] {
        case 0xf0:
            guard groupCount == 0, bytes[6] > 0 else { valid = false; return }
            groupCount = Int(bytes[6])
            start = stamp(2)
            // Some F0 headers name the ring day even when sampling began late.
            // These are wall-clock seconds, before phone offset correction.
            guard start != 0, start != Int(UInt32.max) else { valid = false; return }
            if start % 86400 == 0 { midnight = start }
        case 0xaa:
            let next = stamp(3)
            guard remaining == 0, completedGroups < groupCount,
                  Int(bytes[2]) == completedGroups+1, bytes[7] > 0,
                  next != 0, next != Int(UInt32.max),
                  completedGroups > 0 || next == start || midnight != nil else { valid = false; return }
            if let midnight, !(midnight..<(midnight+86400)).contains(next) {
                valid = false
                return
            }
            start = next
            index = 0
            remaining = Int(bytes[7])
        case 0xa0:
            guard remaining > 0, Int(bytes[6]) == index, stamp(2) == start + index*120 else {
                valid = false
                return
            }
            index += 1
            remaining -= 1
            if remaining == 0 { completedGroups += 1 }
        case 0xff: break
        default: valid = false
        }
    }
}
