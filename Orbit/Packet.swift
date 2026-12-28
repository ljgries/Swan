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
            // 15 one-minute samples. Only 0x28 (light) and 0x63 (deep) are known.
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
