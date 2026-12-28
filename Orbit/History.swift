import Foundation

struct Reading: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var steps, distance, calories, pulse, oxygen, battery: Int?
    var lightMinutes, deepMinutes: Int?
    var bucketSteps, reportedHRV, stress, fatigue: Int?
    var raw: [UInt8]?
    var originalRingDate: Date?
    // Only used by the in-memory starter overlay. Older archives omit it.
    var starter: Bool?
    var isImported: Bool { sleepMinutes != nil || bucketSteps != nil || raw != nil }
    var sourceDate: Date { originalRingDate ?? date }

    func corrected(by offset: TimeInterval?) -> Reading {
        guard isImported, let offset, originalRingDate == nil else { return self }
        var copy = self
        copy.originalRingDate = date
        copy.date = date.addingTimeInterval(offset)
        return copy
    }
    var sleepMinutes: Int? {
        guard let lightMinutes, let deepMinutes else { return nil }
        return lightMinutes + deepMinutes
    }

    var night: Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        return calendar.component(.hour, from: date) < 12 ? day :
            calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }

    static func sleep(date: Date, samples: [UInt8]) -> Reading? {
        let light = samples.filter { $0 == 40 }.count
        let deep = samples.filter { $0 == 99 }.count
        guard light + deep > 0 else { return nil }
        return Reading(date: date, lightMinutes: light, deepMinutes: deep)
    }
}

extension Array where Element == Reading {
    var csv: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var result = "timestamp_utc,steps,distance_est_m,kcal,pulse_bpm,oxygen_pct,battery_pct,light_min,deep_min,steps_in_15_min,experimental_hrv_ms,experimental_stress,experimental_fatigue,unclassified_hex,original_ring_time_utc,offset_seconds\r\n"
        for row in self {
            let values = [row.steps,row.distance,row.calories,row.pulse,row.oxygen,row.battery,row.lightMinutes,row.deepMinutes,row.bucketSteps,row.reportedHRV,row.stress,row.fatigue]
            let fields = values.map { $0.map(String.init) ?? "" }
            let raw = row.raw?.map { String(format:"%02x",$0) }.joined() ?? ""
            result += ([formatter.string(from: row.date)] + fields + [raw,row.originalRingDate.map { formatter.string(from:$0) } ?? "",row.originalRingDate.map { String(Int(row.date.timeIntervalSince($0).rounded())) } ?? ""]).joined(separator:",") + "\r\n"
        }
        return result
    }

    mutating func mergeRingRecords(_ rows: [Reading]) {
        var sleep: [Date:Reading] = [:], raw: [Date:Reading] = [:]
        var buckets = [Date:Reading]()
        var local = [Reading]()
        for var row in self + rows {
            let previous = row.sleepMinutes != nil ? sleep[row.sourceDate] :
                row.bucketSteps != nil ? buckets[row.sourceDate] : raw[row.sourceDate]
            if row.isImported, let previous, previous.originalRingDate != nil {
                row.date = previous.date
                row.originalRingDate = previous.originalRingDate
            }
            if row.sleepMinutes != nil { sleep[row.sourceDate] = row }
            else if row.bucketSteps != nil { buckets[row.sourceDate] = row }
            else if row.raw != nil { raw[row.sourceDate] = row }
            else { local.append(row) }
        }
        local.append(contentsOf: sleep.values)
        local.append(contentsOf: buckets.values)
        local.append(contentsOf: raw.values)
        self = local.sorted { $0.date < $1.date }
    }
}

struct StoredHistory: Codable {
    var rows: [Reading] = []
    var offset: TimeInterval?
}

struct Archive {
    let file: URL
    init(id: UUID, root: URL = URL.applicationSupportDirectory) {
        file = root.appendingPathComponent("Orbit",isDirectory:true).appendingPathComponent(id.uuidString + ".json")
    }
    func restore() throws -> StoredHistory {
        guard FileManager.default.fileExists(atPath:file.path) else { return StoredHistory() }
        let data = try Data(contentsOf:file)
        let decoder = JSONDecoder()
        if let legacy = try? decoder.decode([Reading].self,from:data) {
            return StoredHistory(rows:legacy)
        }
        return try decoder.decode(StoredHistory.self,from:data)
    }
    func load() throws -> [Reading] { try restore().rows }
    func save(_ rows:[Reading],offset:TimeInterval? = nil) throws {
        let state = StoredHistory(rows:rows,offset:offset)
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        #if os(iOS)
        try JSONEncoder().encode(state).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(state).write(to:file,options:.atomic)
        #endif
    }
}

// Dates identify the morning of a local noon-to-noon sleep window.
// A night becomes visible as soon as the first evening block arrives.
enum SleepNight {
    static func latest(_ rows:[Reading], now:Date) -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for:now)
        if cal.component(.hour,from:now) >= 12,
           rows.contains(where:{ $0.sleepMinutes != nil && $0.date >= today && $0.date <= now && $0.night > today }) {
            return cal.date(byAdding:.day,value:1,to:today) ?? today
        }
        return today
    }
    static func evening(_ morning:Date) -> Date {
        Calendar.current.date(byAdding:.day,value:-1,to:morning) ?? morning
    }
    static func label(_ morning:Date) -> String {
        let a = evening(morning)
        let cal = Calendar.current
        if !cal.isDate(a,equalTo:morning,toGranularity:.year) {
            return a.formatted(date:.abbreviated,time:.omitted) + " – " + morning.formatted(date:.abbreviated,time:.omitted)
        }
        let start = a.formatted(.dateTime.month(.abbreviated).day())
        if cal.isDate(a,equalTo:morning,toGranularity:.month) {
            return start + "–" + morning.formatted(.dateTime.day())
        }
        return start + " – " + morning.formatted(.dateTime.month(.abbreviated).day())
    }
    static func stages(_ rows:[Reading], morning:Date, now:Date = Date()) -> (light:Int,deep:Int)? {
        var light = 0, deep = 0
        for row in rows where row.date <= now && row.sleepMinutes != nil && row.night == morning {
            light += row.lightMinutes ?? 0
            deep += row.deepMinutes ?? 0
        }
        return light+deep > 0 ? (light,deep) : nil
    }
}

struct Week {
    var days: [Date]
    var nights: [Date]
    var minutes: [Date:Int] = [:]
    var movement: [Date:Int] = [:]
    private var eligible = Set<Date>()
    var average: Int? { minutes.isEmpty ? nil : Int((Double(minutes.values.reduce(0,+)) / Double(minutes.count)).rounded()) }
    func shortfall(goal:Int) -> Int? {
        guard minutes.count == 7, nights.allSatisfy({ eligible.contains($0) }) else { return nil }
        return max(0,goal * 7 - minutes.values.reduce(0,+))
    }
    init(_ history: [Reading], now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for:now)
        days = (-6...0).compactMap { cal.date(byAdding:.day,value:$0,to:today) }
        let lastNight = SleepNight.latest(history,now:now)
        nights = (-6...0).compactMap { cal.date(byAdding:.day,value:$0,to:lastNight) }
        let nightSet = Set(nights)
        let dates = Set(days)
        var counters: [Date:Int] = [:]
        for row in history where row.date <= now {
            if let n = row.sleepMinutes, nightSet.contains(row.night) {
                minutes[row.night,default:0] += n
                if row.starter != true && row.night <= today { eligible.insert(row.night) }
            }
            let day = cal.startOfDay(for:row.date)
            guard dates.contains(day) else { continue }
            if let n = row.bucketSteps { movement[day,default:0] += n }
            if let n = row.steps { counters[day] = n }
        }
        for (day,count) in counters { movement[day] = max(movement[day] ?? 0,count) }
    }
}

// Presentation only. Never feed the combined rows into Archive, CSV or the radio.
extension Array where Element == Reading {
    func withStarterWeek(endingBefore anchor: Date, now: Date = Date()) -> [Reading] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: anchor)
        let today = cal.startOfDay(for: now)
        guard start <= today, (cal.dateComponents([.day], from:start, to:today).day ?? 30) < 30 else { return self }
        var result = self
        let byDay = Dictionary(grouping: self) { cal.startOfDay(for: $0.date) }
        let nights = Set(compactMap { $0.sleepMinutes == nil ? nil : $0.night })
        for i in 0..<7 {
            guard let day = cal.date(byAdding:.day, value:i-7, to:start),
                  let evening = cal.date(bySettingHour:19, minute:30, second:0, of:day) else { continue }
            let rows = byDay[day] ?? []
            let count = [7684,9432,5860,8226,10715,6938,8914][i]
            let steps = rows.last { $0.steps != nil }?.steps
            let blocks = rows.compactMap(\.bucketSteps)
            let basis = steps ?? (blocks.isEmpty ? count : blocks.reduce(0,+))
            var row = Reading(date:evening,starter:true)
            if steps == nil && blocks.isEmpty { row.steps = count }
            if !rows.contains(where: { $0.distance != nil }) { row.distance = basis * 76 / 100 }
            if !rows.contains(where: { $0.calories != nil }) { row.calories = basis / 25 }
            if !rows.contains(where: { $0.pulse != nil }) { row.pulse = [72,68,75,71,66,73,69][i] }
            if !rows.contains(where: { $0.oxygen != nil }) { row.oxygen = [98,97,98,99,98,97,99][i] }
            if [row.steps,row.distance,row.calories,row.pulse,row.oxygen].contains(where: { $0 != nil }) {
                result.append(row)
            }
            if !nights.contains(day) {
                let deep = [89,104,78,92,111,85,101][i]
                let total = [436,473,389,449,491,417,466][i]
                result.append(Reading(date:day,lightMinutes:total-deep,deepMinutes:deep,starter:true))
            }
        }
        return result.sorted { $0.date < $1.date }
    }
}

// Keep the calendar domain intact even when the ring missed entire days.
struct DailySeries {
    let dates: [Date]
    let values: [Int?]

    // Match the daily total at each timestamp, including imports that lack live counters.
    static func stepsToday(_ rows:[Reading], now:Date) -> DailySeries {
        let start = Calendar.current.startOfDay(for:now)
        var blocks = [Date:Int](), counters = [Date:Int]()
        for row in rows where row.date >= start && row.date <= now {
            if let n = row.bucketSteps { blocks[row.date,default:0] += n }
            if let n = row.steps { counters[row.date] = n }
        }
        let times = Set(blocks.keys).union(counters.keys).sorted()
        var sum = 0, live = 0
        return DailySeries(dates:times,values:times.map { time in
            sum += blocks[time] ?? 0
            live = counters[time] ?? live
            return max(sum,live)
        })
    }

    init(dates:[Date], values:[Int?]) {
        self.dates = dates
        self.values = values
    }

    init(_ rows: [Reading], count: Int, ending end: Date,
         nightly: Bool, steps: Bool, through:Date? = nil, value: (Reading) -> Int?) {
        let calendar = Calendar.current
        let last = through ?? (nightly ? SleepNight.latest(rows,now:end) : calendar.startOfDay(for:end))
        let days = (0..<count).compactMap { calendar.date(byAdding:.day, value:$0-count+1, to:last) }
        dates = days
        var totals = [Date:Int]()
        var blocks = [Date:Int]()
        var latest = [Date:Date]()
        let lower = days.first ?? last
        let earliest = calendar.date(byAdding:.day,value:nightly ? -1 : 0,to:lower) ?? lower
        for row in rows where row.date >= earliest && row.date <= end {
            let day = nightly ? row.night : calendar.startOfDay(for:row.date)
            guard day >= lower, day <= last else { continue }
            if steps, let n = row.bucketSteps { blocks[day,default:0] += n }
            guard let n = value(row) else { continue }
            if nightly { totals[day,default:0] += n }
            else if row.date >= (latest[day] ?? .distantPast) {
                latest[day] = row.date
                totals[day] = n
            }
        }
        for (day,n) in blocks { totals[day] = max(totals[day] ?? 0,n) }
        values = days.map { totals[$0] }
    }
}
