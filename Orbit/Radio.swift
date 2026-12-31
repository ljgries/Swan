import Foundation
import CoreBluetooth
import Combine

final class Radio: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status = "Find your ring to start" {
        didSet {
            #if DEBUG && os(iOS) && !targetEnvironment(simulator)
            UserDefaults.standard.set(status,forKey:"lastConnectionStatus")
            #endif
        }
    }
    @Published var found: [CBPeripheral] = []
    @Published var selected: CBPeripheral?
    @Published var ready = false
    @Published var scanning = false
    @Published var remembered: CBPeripheral?
    @Published var permissionDenied = false
    private var lastID: UUID? {
        UserDefaults.standard.string(forKey:"lastRing").flatMap { UUID(uuidString:$0) }
    }
    @Published var firmware: String?
    private(set) var ringOffset: TimeInterval?
    private var notify: CBCharacteristic?
    private var remaining = 0
    private var importSpan = 0
    @Published var signal: Int?
    @Published var oxygen: Int?
    private var plan: TrackingPlan? { selected.map { TrackingPlan(id:$0.identifier) } }
    private var paused = false
    private var manualDiscovery = false
    private var automaticMeasurement = false
    @Published var scheduleConfirmed: Bool?
    @Published var autoSync = (UserDefaults.standard.object(forKey:"trackingEnabled") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(autoSync, forKey:"trackingEnabled")
            if !autoSync && automaticMeasurement { stopMeasurement() }
            if ready && !busy { setSchedule(autoSync) }
            if autoSync { resumeTracking() }
        }
    }

    func resumeTracking() {
        guard !paused else { return }
        if ready { runDue(); return }
        guard autoSync, lastID != nil, selected == nil, !scanning else { return }
        if manager == nil { createManager() }
        else if manager.state == .poweredOn { reconnect(manager) }
    }

    private func createManager() {
        #if os(iOS) && !targetEnvironment(simulator)
        manager = CBCentralManager(delegate:self, queue:nil, options:[
            CBCentralManagerOptionRestoreIdentifierKey:"com.example.OrbitRing.central"
        ])
        #else
        manager = CBCentralManager(delegate:self,queue:nil)
        #endif
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String:Any]) {
        guard autoSync, !manualDiscovery, let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first(where: { $0.identifier == lastID }) else { return }
        selected = p
        p.delegate = self
    }

    @discardableResult private func reconnect(_ central: CBCentralManager) -> Bool {
        guard autoSync, !paused, !manualDiscovery, selected == nil, let id = lastID,
              let p = central.retrievePeripherals(withIdentifiers:[id]).first else { return false }
        selected = p
        p.delegate = self
        status = "Waiting for saved ring…"
        central.connect(p)
        watchConnection(p)
        return true
    }

    private func runDue() {
        guard ready, !busy, let plan,
              let task = plan.next(enabled:autoSync,battery:battery),
              writable || task == .schedule else { return }
        if task != .schedule { plan.mark(task) }
        switch task {
        case .schedule: setSchedule(autoSync)
        case .activity: refresh()
        case .week: importWeek()
        case .sleep: refreshSleep()
        case .stored: importRawHistory()
        case .oxygen: automaticMeasurement = true; toggleOxygen()
        case .pulse: automaticMeasurement = true; togglePulse()
        }
    }
    private var starterAnchor: Date?
    private(set) var chartHistory: [Reading] = []
    @Published private(set) var history: [Reading] = [] {
        didSet {
            let chart = SleepNight.separateAfternoon(history).localCounters()
            chartHistory = starterAnchor.map { chart.withStarterWeek(endingBefore:$0) } ?? chart
        }
    }
    @Published private(set) var lightMinutes: Int?
    @Published private(set) var deepMinutes: Int?
    @Published private(set) var sleepDate: Date?
    @Published private(set) var rawCount = 0
    var sleepMinutes: Int? { lightMinutes.map { $0 + (deepMinutes ?? 0) } }
    var csv: String { history.csv }
    private enum Job { case pulse, oxygen, activity, sleep, raw, schedule, locate }
    @Published private(set) var passiveOxygen = [Reading]()
    var latestMovementMinutes: Int? {
        guard ready, firmware == "003A002AV138",
              let row = history.last(where: { $0.steps != nil }),
              row.date == synced, let live = row.ringFrame, let summary = row.activitySummary else { return nil }
        return Packet.movementMinutes(activity:live,summary:summary)
    }
    private var passiveTrace = OxygenTrace()
    private var oxygenTrace = OxygenTrace()
    @Published private var job: Job? {
        didSet {
            if job == .oxygen { passiveTrace = OxygenTrace() }
            else { oxygenTrace = OxygenTrace() }
        }
    }
    var busy: Bool { job != nil }
    var measuring: Bool { job == .pulse || measuringOxygen }
    var measuringOxygen: Bool { job == .oxygen }
    private var archive: Archive?
    private var pending: [Reading] = []
    private var activityPollID: UUID?
    private var transfer = HistoryTransfer()
    private var batteryChar: CBCharacteristic?
    private var periodic: Timer?
    private var writable = true
    var canRecord: Bool { writable }
    @Published private(set) var archiveError: String?

    #if TESTING
    init(testArchive: Archive) {
        super.init()
        loadArchive(testArchive)
        ready = true
    }
    #endif

    #if targetEnvironment(simulator) || ORBIT_DEMO
    private func previewHistory() {
        // Simulated values are never written to the device archive.
        let cal = Calendar.current
        let today = cal.startOfDay(for:Date())
        for offset in (0..<28).reversed() {
            let day = cal.date(byAdding:.day,value:-offset,to:today)!
            let stamp = offset == 0 ? Date() : day.addingTimeInterval(72000)
            let n = [6240,10452,5340,9700,8590,7880,9140][offset%7] + (offset/7)*((offset%4)-2)*456
            let bpm = [69,66,70,81,75,68,72][offset%7] + (offset/7)*((offset%3)-1)*3
            let deep = [121,110,119,76,97,108,79][offset%7]
            let total = [492,458,478,380,445,435,392][offset%7] + (offset/7)*((offset%5)-2)*9
            history.append(Reading(date:day,lightMinutes:total-deep,deepMinutes:deep))
            if offset == 0 && CommandLine.arguments.contains("--today") {
                for (i, percent) in [0,4,22,24,42,65,67,81,93].enumerated() {
                    let moment = day.addingTimeInterval(stamp.timeIntervalSince(day)*Double(i+1)/10)
                    history.append(Reading(date:moment,steps:n*percent/100,pulse:65+(i*11)%21))
                }
            }
            history.append(Reading(date:stamp,steps:n,distance:n*76/100,calories:n/25,pulse:bpm,
                                   oxygen:[98,97,99,96,98,97,98][offset%7],battery:86,
                                   reportedHRV:75+offset%9,stress:38+offset%21,fatigue:6,activeMinutes:[36,52,24,57,48,26,62][offset%7]))
        }
        status = "Simulator • Sample data"
        summarize()
    }
    #endif

    override init() {
        super.init()
        #if targetEnvironment(simulator) || ORBIT_DEMO
        if CommandLine.arguments.contains("--starter") {
            starterAnchor = Date()
            history = []
        } else { previewHistory() }
        #else
        #if os(iOS)
        let defaults = UserDefaults.standard
        let keyName = "starterWeekDate"
        if defaults.object(forKey:keyName) == nil {
            defaults.set(Date(),forKey:keyName)
        }
        starterAnchor = defaults.object(forKey:keyName) as? Date
        chartHistory = starterAnchor.map { history.withStarterWeek(endingBefore:$0) } ?? history
        #endif
        if let key = UserDefaults.standard.string(forKey:"lastRing"), let id = UUID(uuidString:key) {
            loadHistory(id)
        }
        #endif
    }

    private func loadHistory(_ id: UUID) {
        loadArchive(Archive(id:id))
    }

    private func loadArchive(_ store: Archive) {
        // Reconnecting must not replace newer in-memory readings with stale disk data.
        if archive?.file == store.file && writable { return }
        archive = store
        passiveOxygen = []
        passiveTrace = OxygenTrace()
        activityPollID = nil
        archiveError = nil
        writable = true
        ringOffset = nil
        do {
            let state = try store.restore()
            history = state.rows
            passiveOxygen = Array((state.passiveOxygen ?? []).suffix(32))
            ringOffset = state.offset
        }
        catch {
            writable = false
            history = []
            archiveError = "Couldn’t read saved history. Recording is paused until you retry."
        }
        summarize()
    }

    private func summarize() {
        rawCount = history.filter { $0.raw != nil }.count
        let now = Date()
        sleepDate = chartHistory.last { $0.sleepMinutes != nil && $0.date <= now }?.night
        let night = chartHistory.filter { $0.sleepMinutes != nil && $0.date <= now && $0.night == sleepDate }
        lightMinutes = night.isEmpty ? nil : night.compactMap(\.lightMinutes).reduce(0,+)
        deepMinutes = night.isEmpty ? nil : night.compactMap(\.deepMinutes).reduce(0,+)
        let last = history.last { $0.steps != nil }
        synced = last?.date
        steps = last?.steps
        calories = last?.calories
        distance = last?.distance
        pulse = history.last { $0.pulse != nil }?.pulse
        oxygen = history.last { $0.oxygen != nil }?.oxygen
    }

    @discardableResult private func persist(_ rows: [Reading], erasing: Bool = false) -> Bool {
        guard writable else { return false }
        do {
            try archive?.save(rows,offset:ringOffset,passiveOxygen:erasing ? [] : passiveOxygen)
            archiveError = nil
            return true
        } catch {
            archiveError = "New readings haven’t been saved. Try again before closing Swan."
            return false
        }
    }

    private func save() { persist(history) }

    func retryArchive() {
        guard !busy, let archive, archiveError != nil else { return }
        if writable { save() }
        else {
            loadArchive(archive)
            if writable && selected != nil { refresh() }
        }
    }

    func eraseHistory() {
        guard !busy, writable else { return }
        guard persist([],erasing:true) else {
            archiveError = "History wasn’t deleted. Try again to save your readings, then confirm deletion separately."
            return
        }
        #if os(iOS) && !targetEnvironment(simulator)
        UserDefaults.standard.set(false,forKey:"starterWeekDate")
        #endif
        starterAnchor = nil
        passiveTrace = OxygenTrace()
        passiveOxygen = []
        history = []
        activityPollID = nil
        summarize()
    }

    @Published var battery: Int?
    @Published var pulse: Int?
    @Published var steps: Int?
    @Published var distance: Int?
    @Published var calories: Int?
    @Published var synced: Date?
    private var manager: CBCentralManager!
    private var output: CBCharacteristic?
    private var timeout: Timer?
    private var timer: Timer?

    func scan() {
        guard !scanning, selected == nil else { return }
        manualDiscovery = true
        if manager == nil {
            createManager()
        } else { centralManagerDidUpdateState(manager) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        timeout?.invalidate()
        found = []
        remembered = nil
        permissionDenied = central.state == .unauthorized
        guard central.state == .poweredOn else {
            clear()
            switch central.state {
            case .unauthorized: status = "Allow Swan to use Bluetooth in Settings."
            case .poweredOff: status = "Turn Bluetooth on to find your ring."
            case .unsupported: status = "Bluetooth is unavailable on this device."
            default: status = "Waiting for Bluetooth…"
            }
            return
        }
        if let p = selected {
            watchConnection(p)
            if p.state == .connected { centralManager(central,didConnect:p) }
            else if p.state == .disconnected { central.connect(p) }
            return
        }
        if reconnect(central) { return }
        manualDiscovery = false
        status = "Looking for rings…"
        scanning = true
        let services = ["56FF","FEF5","0000FEF5-0000-1000-8000-00805F9B34FB"].map { CBUUID(string:$0) }
        let linked = central.retrieveConnectedPeripherals(withServices:services)
        for ring in linked where ring.identifier == lastID || ring.name?.lowercased().contains("ring") == true {
            if !found.contains(ring) { found.append(ring) }
        }
        if let id = lastID, !found.contains(where: { $0.identifier == id }) {
            remembered = central.retrievePeripherals(withIdentifiers:[id]).first
        }
        if !found.isEmpty { status = "Select a connected ring" }
        central.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
        timeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.scanning = false
            self.manager.stopScan()
            self.status = !self.found.isEmpty ? "Select your ring" : self.remembered == nil ? "No rings found. Wake the ring on its charger and scan again." : "No broadcast. Try reconnecting to your saved ring."
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String:Any], rssi RSSI: NSNumber) {
        let name = ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? ""
        let ids = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard scanning, selected == nil else { return }
        let knownService = ids.contains { ["FEF5","56FF","0000FEF5-0000-1000-8000-00805F9B34FB"].contains($0.uuidString) }
        guard name.lowercased().contains("ring") || p.name?.lowercased().contains("ring") == true ||
              knownService || p.identifier == lastID else { return }
        if remembered == p { remembered = nil }
        if !found.contains(p) {
            found.append(p)
            status = "Select your ring"
        }
    }

    func connect(_ p: CBPeripheral) {
        guard selected == nil, manager?.state == .poweredOn else { return }
        if archiveError != nil && writable && p.identifier != lastID && !persist(history) { return }
        manualDiscovery = false
        paused = false
        remembered = nil
        scanning = false
        manager.stopScan()
        timeout?.invalidate()
        selected = p
        found = []
        p.delegate = self
        status = "Checking compatibility…"
        manager.connect(p)
        watchConnection(p)
    }

    private func watchConnection(_ p: CBPeripheral) {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self, self.selected == p, !self.ready else { return }
            self.manager.cancelPeripheralConnection(p)
            self.clear()
            if p.identifier == self.lastID { self.remembered = p }
            self.status = "No response. Wake the ring and scan again."
            if p.identifier == self.lastID && self.autoSync {
                DispatchQueue.main.asyncAfter(deadline:.now()+45) { [weak self] in
                    guard let self, !self.manualDiscovery, self.manager?.state == .poweredOn else { return }
                    self.resumeTracking()
                }
            }
        }
    }

    func disconnect() {
        paused = true
        if let selected {
            if measuring { stopMeasurement() }
            manager.cancelPeripheralConnection(selected)
        }
        clear()
        status = "Disconnected"
    }

    private func clear() {
        timeout?.invalidate()
        timer?.invalidate()
        automaticMeasurement = false
        passiveTrace = OxygenTrace()
        selected?.delegate = nil
        activityPollID = nil
        selected = nil
        output = nil
        ready = false
        periodic?.invalidate()
        if measuring { save() }
        if !pending.isEmpty { commitPending() }
        job = nil
        firmware = nil
        signal = nil
        batteryChar = nil
        notify = nil
        importSpan = 0
        scanning = false
        battery = nil
        summarize()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == selected else { return }
        clear()
        status = "Connection failed. Try again."
        DispatchQueue.main.asyncAfter(deadline:.now()+30) { [weak self] in self?.resumeTracking() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == selected else { return }
        clear()
        status = "Connection lost"
        reconnect(central)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        if p == selected { p.discoverServices(["56FF","180F","180A"].map { CBUUID(string:$0) }) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p == selected else { return }
        let services = p.services ?? []
        if !services.contains(where: { $0.uuid.uuidString == "56FF" }) {
            timeout?.invalidate()
            disconnect()
            status = "JRING service unavailable"
            return
        }
        for s in services { p.discoverCharacteristics(nil, for:s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p == selected else { return }
        let list = s.characteristics ?? []
        if s.uuid.uuidString == "180A" {
            if let c = list.first(where: { $0.uuid.uuidString == "2A26" && $0.properties.contains(.read) }) { p.readValue(for:c) }
            return
        }
        if s.uuid.uuidString == "180F" {
            if let c = list.first(where: { $0.uuid.uuidString == "2A19" && $0.properties.contains(.read) }) { batteryChar = c; p.readValue(for:c) }
            return
        }
        guard s.uuid.uuidString == "56FF",
              let write = list.first(where: { $0.uuid.uuidString == "33F3" && $0.properties.contains(.write) }),
              let notify = list.first(where: { $0.uuid.uuidString == "33F4" && $0.properties.contains(.notify) }) else { return }
        self.notify = notify
        output = write
        p.setNotifyValue(true, for:notify)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p == selected, c == notify else { return }
        if ready {
            if let error { finish(error.localizedDescription); return }
            if !c.isNotifying {
                // Let the peripheral finish disabling the previous subscription.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.55) { [weak self] in
                    guard let self, self.ready, self.selected == p, self.notify == c, !c.isNotifying else { return }
                    p.setNotifyValue(true,for:c)
                }
            }
            return
        }
        timeout?.invalidate()
        ready = c.isNotifying && error == nil
        guard ready else { disconnect(); status = "Notifications unavailable. Scan again."; return }
        status = "Connected"
        UserDefaults.standard.set(p.identifier.uuidString,forKey:"lastRing")
        loadHistory(p.identifier)
        periodic?.invalidate()
        scheduleConfirmed = plan?.acknowledged
        periodic = Timer.scheduledTimer(withTimeInterval:30,repeats:true) { [weak self] _ in
            self?.runDue()
        }
        p.readRSSI()
        if writable { awaitActivity() }
    }

    private func send(_ request: Request) {
        guard ready, let output else { return }
        selected?.writeValue(request.data, for:output, type:.withResponse)
    }

    private func start(_ action: Job, _ request: Request, _ message: String, seconds: Double = 10) {
        guard ready, !busy else { return }
        job = action
        status = message
        send(request)
        deadline(seconds)
    }

    private func deadline(_ seconds: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds,repeats:false) { [weak self] _ in
            guard let self else { return }
            if self.measuring { self.stopMeasurement() }
            else if self.job == .sleep || self.job == .raw { self.finishImport() }
            else { self.finish("No reply from ring") }
        }
    }

    private func finish(_ message: String) {
        timer?.invalidate()
        job = nil
        automaticMeasurement = false
        status = message
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [weak self] in self?.runDue() }
    }

    func refresh() {
        guard writable, ready, !busy else { return }
        selected?.readRSSI()
        if let batteryChar { selected?.readValue(for:batteryChar) }
        awaitActivity()
        if let notify { selected?.setNotifyValue(false,for:notify) }
    }

    // Re-subscribing returns the current 03 counters. Never send 02 (profile write).
    private func awaitActivity() {
        activityPollID = nil
        plan?.mark(.activity)
        job = .activity
        status = "Reading activity…"
        deadline(10)
        // A connection retained by the OS may not replay the initial counters.
        // Retry once, only while the same request is still waiting.
        let activeTimer = timer
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            guard let self, self.timer === activeTimer, self.job == .activity,
                  self.ready, let notify = self.notify, notify.isNotifying else { return }
            self.status = "Retrying activity sync…"
            self.selected?.setNotifyValue(false,for:notify)
        }
    }

    func importWeek() {
        guard writable, ready, !busy else { return }
        plan?.mark(.week)
        importSpan = 7
        remaining = 6
        start(.sleep,.daily(6),"Importing day 1 of 7…", seconds:5)
    }

    func refreshSleep() {
        guard writable, ready, !busy else { return }
        // Firmware returns calendar days. Stage both replies and merge them once.
        importSpan = 2
        remaining = 1
        start(.sleep,.daily(1),"Syncing yesterday’s activity and sleep…",seconds:5)
    }
    func importRawHistory() {
        guard writable, ready, !busy else { return }
        transfer = HistoryTransfer()
        start(.raw,.history,"Reading stored samples…")
    }
    func locate() { start(.locate,.locate,"Calling ring…") }
    func setSchedule(_ enabled: Bool) {
        guard ready, !busy else { return }
        plan?.markSchedule(enabled)
        start(.schedule,.schedule(enabled),"Updating schedule…")
    }

    func togglePulse() {
        if job == .pulse { stopMeasurement(); return }
        guard writable, ready, !busy else { return }
        plan?.mark(.pulse)
        pulse = nil
        start(.pulse,.pulse,"Measuring pulse • Hold still",seconds:60)
    }

    func toggleOxygen() {
        if measuringOxygen { stopMeasurement(); return }
        guard writable, ready, !busy else { return }
        plan?.mark(.oxygen)
        oxygen = nil
        start(.oxygen,.oxygen,"Reading oxygen • Hold still",seconds:90)
    }

    func stopMeasurement() {
        guard measuring else { return }
        let haveValue = measuringOxygen ? oxygen != nil : pulse != nil
        send(measuringOxygen ? .stopOxygen : .stop)
        finish(haveValue ? "Measurement saved" : "Stopped without a reading")
        save()
    }

    func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil && RSSI.intValue != 127 { signal = RSSI.intValue }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if let error {
            importSpan = 0
            finish(error.localizedDescription)
            commitPending()
        }
    }

    private func commitPending() {
        guard !pending.isEmpty else { return }
        history.mergeRingRecords(pending.map { $0.corrected(by:ringOffset) })
        pending = []
        summarize()
        save()
    }

    private func finishImport() {
        if importSpan > 0 && remaining > 0 {
            remaining -= 1
            status = importSpan == 2 ? "Syncing today’s activity and sleep…" : "Importing day \(7-remaining) of 7…"
            send(.daily(UInt8(remaining)))
            deadline(5)
            return
        }
        importSpan = 0
        let hasSleep = pending.contains { $0.sleepMinutes != nil }
        let message: String
        if job == .raw && transfer.groupCount > 0 && !transfer.complete {
            message = "Saved available blocks. Verified \(transfer.completedGroups) of \(transfer.groupCount) groups."
        } else if job == .sleep && !hasSleep && pending.contains(where: { $0.bucketSteps != nil }) {
            message = "Activity synced · No recognized sleep stages"
        } else if job == .sleep && !hasSleep {
            message = pending.contains { $0.isSleepBlock } ? "Sleep blocks received without recognized stages" : "No sleep blocks returned"
        } else {
            message = "Received \(pending.count) blocks"
        }
        finish(pending.isEmpty ? "No recognized samples received" : message)
        commitPending()
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p == selected, let data = c.value, error == nil else { return }
        if c.uuid.uuidString == "2A19", let value = data.first, value <= 100 { battery = Int(value) }
        if c.uuid.uuidString == "2A26" { firmware = String(data:data,encoding:.utf8) }
        guard c.uuid.uuidString == "33F4" else { return }
        receiveFrame(data)
    }

    // Only a live counter packet supplies the clock anchor. A sleep packet may
    // legitimately be days old. Keep previous calibrated epochs stable on resets.
    func calibrate(ring:Date,now:Date) {
        let delta = now.timeIntervalSince(ring).rounded()
        if let prior = ringOffset, abs(prior - delta) <= 90,
           Calendar.current.isDate(ring.addingTimeInterval(prior),inSameDayAs:now) { return }
        ringOffset = delta
        history = history.map { $0.corrected(by:delta) }.sorted { $0.date < $1.date }
        summarize()
        save()
    }

    func receiveFrame(_ data:Data) {
        if data.first == 0x03 { activityPollID = nil }
        if data.first == 0x13 {
            // Several 03 notifications can share a wall second. Only pair
            // the current poll, even if a later reading has the same clock.
            guard ready, writable, data.count == 20, let id = activityPollID,
                  let index = history.lastIndex(where: { $0.id == id }),
                  let live = history[index].ringFrame, Packet.activityDate(live) != nil,
                  live.dropFirst().prefix(4) == data.dropFirst().prefix(4),
                  (0...5).contains(Date().timeIntervalSince(history[index].date)) else { return }
            activityPollID = nil
            var updated = history[index]
            updated.activitySummary = data
            if firmware == "003A002AV138", let clock = Packet.activityDate(live),
               Calendar.current.isDate(clock,inSameDayAs:updated.date),
               abs(clock.timeIntervalSince(updated.date)) <= 90 {
                updated.activeMinutes = Packet.movementMinutes(activity:live,summary:data)
            }
            history[index] = updated
            save()
            return
        }
        if job == .raw, data.first == 0x16, data.count == 20 {
            transfer.accept(data)
            deadline(4)
        }
        if data.first == 0x28 || data.first == 0x23 { passiveTrace = OxygenTrace() }
        guard let packet = Packet(data) else { return }
        if ready, writable, autoSync, !measuringOxygen, data.first == 0x24 {
            let now = Date()
            if let first = passiveTrace.frames.first, !(0...90).contains(now.timeIntervalSince(first.received)) {
                passiveTrace = OxygenTrace()
            }
            if packet == .oxygenProgress { passiveTrace.record(data,at:now) }
            if case .oxygen = packet, !passiveTrace.frames.isEmpty {
                passiveOxygen.append(Reading(date:now,ringFrame:data,oxygenProgress:passiveTrace.frames))
                passiveOxygen = Array(passiveOxygen.suffix(32))
                passiveTrace = OxygenTrace()
                save()
            }
            return
        }
        if ready, writable, let date = Packet.activityDate(data) {
            calibrate(ring:date,now:Date())
        }
        if packet == .oxygenProgress, measuringOxygen {
            oxygenTrace.record(data)
            return
        }
        if case let .oxygen(value) = packet, measuringOxygen {
            let b = Array(data)
            func field(_ index:Int) -> Int? { (1...254).contains(b[index]) ? Int(b[index]) : nil }
            let row = Reading(pulse:field(1),oxygen:value,reportedHRV:field(8),
                              stress:b[6] <= 100 ? field(6) : nil,fatigue:field(5),ringFrame:data,
                              oxygenProgress:oxygenTrace.frames.isEmpty ? nil : oxygenTrace.frames)
            oxygen = value
            if let rate = row.pulse { pulse = rate; plan?.mark(.pulse) }
            history.append(row)
            stopMeasurement()
            return
        }
        receive(packet, frame:data)
    }

    func receive(_ packet: Packet, frame:Data? = nil) {
        switch packet {
        case let .activity(count, meters, energy):
            guard job == .activity else { return }
            let row = Reading(steps:count,distance:meters,calories:energy,battery:battery,ringFrame:frame)
            steps = count
            distance = meters
            calories = energy
            synced = row.date
            history.append(row)
            activityPollID = row.id
            finish("Activity updated")
            save()
        case .firmware(let version): firmware = version
        case .battery(let percent) where batteryChar == nil: battery = percent
        case .movement(let date, let total) where job == .sleep:
            pending.append(Reading(date:date,bucketSteps:total,ringFrame:frame))
            deadline(3)
        case .pulse(let value) where job == .pulse:
            pulse = value
            history.append(Reading(pulse:value,ringFrame:frame))
            if automaticMeasurement { stopMeasurement() }
        case .pulse(let value) where writable && autoSync && ready && selected != nil && !measuring:
            if let last = history.last(where: { $0.pulse != nil }), Date().timeIntervalSince(last.date) < 30 { return }
            pulse = value
            plan?.mark(.pulse)
            history.append(Reading(pulse:value,ringFrame:frame))
            save()
        case .done where job == .pulse:
            finish(pulse == nil ? "No pulse reading" : "Pulse saved")
            save()
        case .oxygen(let value) where measuringOxygen:
            oxygen = value
            history.append(Reading(oxygen:value))
            stopMeasurement()
        case .oxygenStopped where measuringOxygen: finish("No oxygen reading")
        case .sleep(let date, let samples) where job == .sleep:
            if let row = Reading.sleep(date:date,samples:samples,frame:frame) { pending.append(row) }
            deadline(4)
        case .history(let date, let bytes) where job == .raw:
            pending.append(Reading(date:date,raw:bytes,ringFrame:frame))
            if transfer.complete { finishImport() } else { deadline(4) }
        case .historyDone where job == .raw: finishImport()
        case .located where job == .locate: finish("Ring acknowledged")
        case .scheduled(let on) where job == .schedule:
            plan?.confirm(on)
            scheduleConfirmed = on
            finish(on ? "30-minute checks enabled" : "Automatic checks off")
        default: break
        }
    }
}

// Persist attempts separately for each device. An empty reply must not start a retry loop.
enum TrackingTask: String, CaseIterable {
    case schedule, activity, week, sleep, stored, oxygen, pulse
    var interval: TimeInterval {
        switch self {
        case .schedule: return 3600
        case .activity: return 300
        case .week: return 86400
        case .sleep: return 10800
        case .stored: return 43200
        case .oxygen: return 14400
        case .pulse: return 1800
        }
    }
}

struct TrackingPlan {
    let id: UUID
    var defaults = UserDefaults.standard
    private var prefix: String { "tracking." + id.uuidString + "." }
    var acknowledged: Bool? { defaults.object(forKey:prefix+"ack") as? Bool }
    private var requested: Bool? { defaults.object(forKey:prefix+"requested") as? Bool }
    func markSchedule(_ enabled: Bool, now: Date = Date()) {
        defaults.set(enabled,forKey:prefix+"requested")
        mark(.schedule,now:now)
    }
    func confirm(_ enabled: Bool) {
        defaults.set(enabled,forKey:prefix+"ack")
        if requested == enabled { defaults.removeObject(forKey:prefix+"requested") }
    }
    func mark(_ task: TrackingTask, now: Date = Date()) {
        defaults.set(now,forKey:prefix+task.rawValue)
        if task == .week { defaults.set(now,forKey:prefix+"sleep") }
    }
    func next(enabled: Bool, battery: Int?, now: Date = Date()) -> TrackingTask? {
        for task in TrackingTask.allCases {
            if task == .schedule {
                // Throttle retries of the same command, never a reversal.
                if let requested {
                    if requested != enabled { return .schedule }
                } else if let acknowledged {
                    if acknowledged != enabled { return .schedule }
                    continue
                } else if !enabled { continue }
            } else if !enabled { continue }
            if (task == .pulse || task == .oxygen), let battery, battery <= 10 { continue }
            if let last = defaults.object(forKey:prefix+task.rawValue) as? Date,
               last <= now, now.timeIntervalSince(last) < task.interval { continue }
            return task
        }
        return nil
    }
}
