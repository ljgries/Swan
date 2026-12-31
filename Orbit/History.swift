import Foundation

// Preserve progress only with the completed check. Never chart these as readings.
struct OxygenProgressFrame: Codable {
    let received: Date
    let data: Data
}

struct OxygenTrace {
    private(set) var frames: [OxygenProgressFrame] = []
    mutating func record(_ data: Data, at date: Date = Date()) {
        guard data.count == 20, data.first == 0x24, data.dropFirst(4).first == 0 else { return }
        if frames.count == 96 { frames.removeFirst() }
        frames.append(OxygenProgressFrame(received: date, data: data))
    }
}

struct Reading: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var steps, distance, calories, pulse, oxygen, battery: Int?
    var lightMinutes, deepMinutes: Int?
    var bucketSteps, reportedHRV, stress, fatigue: Int?
    var raw: [UInt8]?
    // Exact BLE history notification, before timestamp correction or aggregation.
    // This is a protocol record, not an optical or motion waveform.
    var ringFrame: Data?
    // Companion to the same activity poll. Never a separate chart observation.
    var activitySummary: Data?
    // Only apply a ring-day counter to the local goal when the clocks agree.
    var activeMinutes: Int?
    var oxygenProgress: [OxygenProgressFrame]?
    var isSleepBlock: Bool { sleepMinutes != nil || ringFrame?.first == 0x11 }
    var originalRingDate: Date?
    // Only used by the in-memory starter overlay. Older archives omit it.
    var starter: Bool?
    var isImported: Bool { isSleepBlock || bucketSteps != nil || raw != nil }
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

    static func sleep(date: Date, samples: [UInt8], frame:Data? = nil) -> Reading? {
        let light = samples.filter { $0 == 40 }.count
        let deep = samples.filter { $0 == 99 }.count
        guard light + deep > 0 else {
            guard let frame, frame.first == 0x11 else { return nil }
            return Reading(date:date,ringFrame:frame)
        }
        return Reading(date: date, lightMinutes: light, deepMinutes: deep, ringFrame:frame)
    }
}

extension Array where Element == Reading {
    // 0x03 uses little-endian local wall seconds, independent of phone time.
    private func ringSeconds(_ row:Reading) -> UInt32? {
        guard let data = row.ringFrame, data.count == 20, data.first == 3 else { return nil }
        let seconds = data.dropFirst().prefix(4).reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard seconds != 0, seconds != UInt32.max else { return nil }
        return seconds
    }

    // Correct only the chart copy. Keep original counters and packet bytes
    // in the archive so a reset can always be audited or reinterpreted.
    func localCounters(calendar: Calendar = .current) -> [Reading] {
        var result = self
        var last: Reading?
        var carry = [0,0,0], high = [0,0,0]
        var sawReset = false
        for i in indices.filter({ self[$0].steps != nil }).sorted(by:{ self[$0].date < self[$1].date }) {
            let row = self[i]
            let current = [row.steps ?? 0,row.distance ?? 0,row.calories ?? 0]
            var ringMidnight = false
            var sameRingDay = false
            if let prior = last, let a = ringSeconds(prior), let b = ringSeconds(row), b >= a,
               abs(Double(b-a) - row.date.timeIntervalSince(prior.date)) <= 90 {
                sameRingDay = a/86400 == b/86400
                ringMidnight = !sameRingDay && calendar.isDate(row.date,inSameDayAs:prior.date)
            }
            if let prior = last, !calendar.isDate(row.date,inSameDayAs:prior.date) {
                // Before clock repair the ring could carry yesterday's counter
                // through local midnight. Only remove a directly observed carry.
                let continued = (sameRingDay || (sawReset && row.ringFrame == nil)) &&
                    row.date.timeIntervalSince(prior.date) < 12*3600 && current == high
                carry = continued ? high.map { -$0 } : [0,0,0]
                high = [0,0,0]
                sawReset = false
            }
            // A missed midnight poll can leave a new day's counter above the
            // drop threshold. Trust the boundary only when both clocks agree.
            if ringMidnight || (current[0] < high[0] && current[0] <= high[0]/4 &&
               current[1] < high[1] && current[2] <= high[2]) {
                for j in high.indices { carry[j] += high[j] }
                high = [0,0,0]
                sawReset = true
            }
            for j in high.indices { high[j] = Swift.max(high[j],current[j]) }
            result[i].steps = carry[0]+high[0]
            if row.distance != nil { result[i].distance = carry[1]+high[1] }
            if row.calories != nil { result[i].calories = carry[2]+high[2] }
            last = row
        }
        return result
    }

    var csv: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var result = "timestamp_utc,steps,distance_est_m,kcal,pulse_bpm,oxygen_pct,battery_pct,light_min,deep_min,steps_in_15_min,experimental_hrv_raw,experimental_stress,experimental_fatigue,unclassified_hex,ring_frame_hex,original_ring_time_utc,offset_seconds,activity_summary_hex,oxygen_progress_utc_hex\r\n"
        for row in self {
            let values = [row.steps,row.distance,row.calories,row.pulse,row.oxygen,row.battery,row.lightMinutes,row.deepMinutes,row.bucketSteps,row.reportedHRV,row.stress,row.fatigue]
            let fields = values.map { $0.map(String.init) ?? "" }
            let raw = row.raw?.map { String(format:"%02x",$0) }.joined() ?? ""
            let frame = row.ringFrame?.map { String(format:"%02x",$0) }.joined() ?? ""
            let summary = row.activitySummary?.map { String(format:"%02x",$0) }.joined() ?? ""
            let progress = row.oxygenProgress?.map { event in
                formatter.string(from:event.received) + "=" + event.data.map { String(format:"%02x",$0) }.joined()
            }.joined(separator:"|") ?? ""
            let offset = row.originalRingDate.map { String(Int(row.date.timeIntervalSince($0).rounded())) } ?? ""
            result += ([formatter.string(from: row.date)] + fields + [raw,frame,row.originalRingDate.map { formatter.string(from:$0) } ?? "",offset,summary,progress]).joined(separator:",") + "\r\n"
        }
        return result
    }

    mutating func mergeRingRecords(_ rows: [Reading], now: Date = Date()) {
        var sleep: [Date:Reading] = [:], raw: [Date:Reading] = [:]
        var buckets = [Date:Reading]()
        var local = [Reading]()
        for var row in self + rows {
            let previous = row.isSleepBlock ? sleep[row.sourceDate] :
                row.bucketSteps != nil ? buckets[row.sourceDate] : raw[row.sourceDate]
            // A repeated device timestamp can belong to a different clock epoch.
            // Keep historical corrections unless they put the reading days ahead.
            if row.isImported, let previous, previous.originalRingDate != nil,
               previous.date <= now.addingTimeInterval(86400) || row.date > now.addingTimeInterval(86400) {
                row.date = previous.date
                row.originalRingDate = previous.originalRingDate
            }
            if row.isSleepBlock { sleep[row.sourceDate] = row }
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
    // Unrequested completed sequences are diagnostic only, separate from chart rows.
    var passiveOxygen: [Reading]? = nil
    var rows: [Reading] = []
    var offset: TimeInterval?

    mutating func repairFutureImports(now: Date = Date()) {
        guard let offset, abs(offset) <= 90 else { return }
        var changed = false
        for i in rows.indices {
            guard rows[i].isImported, let source = rows[i].originalRingDate,
                  rows[i].date.timeIntervalSince(now) > 86400,
                  rows[i].ringFrame?.count == 20 else { continue }
            let corrected = source.addingTimeInterval(offset)
            guard corrected <= now.addingTimeInterval(86400), corrected < rows[i].date else { continue }
            rows[i].date = corrected
            changed = true
        }
        if changed { rows.sort { $0.date < $1.date } }
    }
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
        var state = try decoder.decode(StoredHistory.self,from:data)
        state.repairFutureImports()
        return state
    }
    func load() throws -> [Reading] { try restore().rows }
    func save(_ rows:[Reading],offset:TimeInterval? = nil, passiveOxygen:[Reading] = []) throws {
        let state = StoredHistory(passiveOxygen:passiveOxygen.isEmpty ? nil : passiveOxygen,rows:rows,offset:offset)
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
    // Retain every block in the archive. For display, separate a brief
    // afternoon episode only when a longer overnight session exists.
    static func separateAfternoon(_ rows:[Reading], now:Date = Date()) -> [Reading] {
        let nights = Dictionary(grouping:rows.filter { $0.sleepMinutes != nil && $0.date <= now },by:{ $0.night })
        var excluded = Set<UUID>()
        for blocks in nights.values {
            let sorted = blocks.sorted { $0.date < $1.date }
            guard let split = sorted.firstIndex(where: {
                let hour = Calendar.current.component(.hour,from:$0.date)
                return hour >= 18 || hour < 12
            }), split > 0 else { continue }
            let early = sorted.prefix(split)
            guard early.compactMap(\.sleepMinutes).reduce(0,+) <= 60,
                  sorted[split...].compactMap(\.sleepMinutes).reduce(0,+) >= 120,
                  sorted[split].date.timeIntervalSince(sorted[split-1].date) >= 2*3600 + 900 else { continue }
            excluded.formUnion(early.map(\.id))
        }
        return excluded.isEmpty ? rows : rows.filter { !excluded.contains($0.id) }
    }

    // Use the newest actual night through this morning. A pre-midnight
    // fragment belongs to tomorrow and should not displace the previous night.
    static func lastRecorded(_ rows:[Reading], now:Date) -> (morning:Date,minutes:Int)? {
        let today = Calendar.current.startOfDay(for:now)
        var totals = [Date:Int]()
        for row in rows where row.starter != true && row.date <= now {
            guard let minutes = row.sleepMinutes, minutes > 0 else { continue }
            let morning = row.night
            if morning <= today { totals[morning,default:0] += minutes }
        }
        guard let morning = totals.keys.max(), let minutes = totals[morning] else { return nil }
        return (morning,minutes)
    }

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
    // Only describe gaps between observed blocks. Neither endpoint establishes
    // when the wearer fell asleep or woke up.
    struct RecordingWindow {
        var span: DateInterval
        var gaps: [DateInterval] = []
    }
    // Display only. A pause of two hours separates the recorded ranges, with
    // no assumption about wakefulness, sensor wear or sleep in between.
    static func recordingWindows(_ rows:[Reading], morning:Date, now:Date = Date()) -> [RecordingWindow] {
        let dates = rows.compactMap { row -> Date? in
            guard row.starter != true, let minutes = row.sleepMinutes, (1...15).contains(minutes),
                  row.date <= now, row.night == morning else { return nil }
            return row.date
        }.sorted()
        var windows = [RecordingWindow]()
        for start in dates {
            let block = DateInterval(start:start,duration:900)
            guard let last = windows.last, start.timeIntervalSince(last.span.end) < 7200 else {
                windows.append(RecordingWindow(span:block))
                continue
            }
            let i = windows.count-1
            if start.timeIntervalSince(last.span.end) >= 60 {
                windows[i].gaps.append(DateInterval(start:last.span.end,end:start))
            }
            windows[i].span.end = block.end
        }
        return windows
    }
    static func gaps(_ rows:[Reading], morning:Date, now:Date = Date()) -> [DateInterval] {
        recordingWindows(rows,morning:morning,now:now).flatMap(\.gaps)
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
        }
        return result.sorted { $0.date < $1.date }
    }
}

// Keep the calendar domain intact even when the ring missed entire days.
struct LocalDayAxis {
    let span: DateInterval
    init(_ date:Date, calendar:Calendar = .current) {
        let start = calendar.startOfDay(for:date)
        span = DateInterval(start:start,end:calendar.date(byAdding:.day,value:1,to:start)!)
    }
    func fraction(_ date:Date) -> Double {
        min(1,max(0,date.timeIntervalSince(span.start)/span.duration))
    }
    func tick(_ i:Int) -> Date {
        span.start.addingTimeInterval(span.duration*Double(i)/4)
    }
}

struct DailySeries {
    let dates: [Date]
    let values: [Int?]

    // Count occupied local minutes once, even across overlapping syncs. The
    // chart uses the larger of the imported count and an aligned summary.
    static func activity(_ rows:[Reading], count:Int, end:Date, through:Date? = nil, intraday:Bool = false) -> DailySeries {
        let cal = Calendar.current
        let last = cal.startOfDay(for:through ?? end)
        let days = (0..<count).compactMap { cal.date(byAdding:.day,value:$0-count+1,to:last) }
        let lower = days.first ?? last
        var minutes = Set<Date>()
        var counters = [Date:Int]()
        for row in rows where row.starter != true && row.date <= end && row.date >= lower.addingTimeInterval(-900) {
            if let n = row.activeMinutes, row.date >= lower {
                let key = intraday ? row.date : cal.startOfDay(for:row.date)
                counters[key] = max(n,counters[key] ?? 0)
            }
            guard let data=row.ringFrame, data.count==20, data.first==0x10 else { continue }
            for (i,n) in data.dropFirst(5).enumerated() where n>0 {
                let stamp = row.date.addingTimeInterval(Double(i)*60)
                guard stamp>=lower, stamp<=end, let minute=cal.dateInterval(of:.minute,for:stamp)?.start else { continue }
                minutes.insert(minute)
            }
        }
        if intraday {
            var total=0, high=0
            let x=minutes.union(counters.keys).sorted()
            return DailySeries(dates:x,values:x.map { t in
                if minutes.contains(t) { total += 1 }
                high = max(high,counters[t] ?? 0)
                return max(high,total)
            })
        }
        var sums=[Date:Int]()
        for t in minutes { sums[cal.startOfDay(for:t),default:0] += 1 }
        return DailySeries(dates:days,values:days.map { day in
            guard sums[day] != nil || counters[day] != nil else { return nil }
            return max(counters[day] ?? 0,sums[day] ?? 0)
        })
    }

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
         nightly: Bool, steps: Bool, through:Date? = nil, pulse:Bool = false, now:Date = Date(), value: (Reading) -> Int?) {
        let calendar = Calendar.current
        let last = through ?? (nightly ? SleepNight.latest(rows,now:end) : calendar.startOfDay(for:end))
        let days = (0..<count).compactMap { calendar.date(byAdding:.day, value:$0-count+1, to:last) }
        dates = days
        var totals = [Date:Int]()
        var blocks = [Date:Int]()
        var latest = [Date:Date]()
        var samples = [Date:Int]()
        let today = calendar.startOfDay(for:now)
        let lower = days.first ?? last
        let earliest = calendar.date(byAdding:.day,value:nightly ? -1 : 0,to:lower) ?? lower
        for row in rows where row.date >= earliest && row.date <= end {
            let day = nightly ? row.night : calendar.startOfDay(for:row.date)
            guard day >= lower, day <= last else { continue }
            if steps, let n = row.bucketSteps { blocks[day,default:0] += n }
            guard let n = value(row) else { continue }
            if pulse {
                guard (1...254).contains(n), row.date <= now, row.raw == nil else { continue }
                if day < today {
                    totals[day,default:0] += n
                    samples[day,default:0] += 1
                    continue
                }
            }
            if nightly { totals[day,default:0] += n }
            else if row.date >= (latest[day] ?? .distantPast) {
                latest[day] = row.date
                totals[day] = n
            }
        }
        for (day,n) in blocks { totals[day] = max(totals[day] ?? 0,n) }
        for (day,n) in samples {
            totals[day] = Int((Double(totals[day] ?? 0)/Double(n)).rounded())
        }
        values = days.map { totals[$0] }
    }
}
