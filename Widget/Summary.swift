import Foundation
import Security
import WidgetKit

struct SwanSummary: Codable {
    var day: Date
    var pulse: [Int] = []
    var steps: Int?
    var sleep: Int?

    static let kind = "SwanSummary"
    // Share only the values visible on the widget. No raw history or cloud sync.
    static var query: [String:Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey:"SwanGroup") as? String else { return nil }
        return [kSecClass as String:kSecClassGenericPassword,
                kSecAttrService as String:kind, kSecAttrAccount as String:"today",
                kSecAttrAccessGroup as String:group]
    }
    static func read() -> SwanSummary? {
        guard var q = query else { return nil }
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self,from:data)
    }

    #if !SWAN_WIDGET
    static func publish(_ rows:[Reading]) {
        guard let q = query else { return }
        let now = Date()
        let today = Calendar.current.startOfDay(for:now)
        let real = rows.filter { $0.starter != true && $0.date <= now }
        if real.isEmpty {
            SecItemDelete(q as CFDictionary)
            WidgetCenter.shared.reloadTimelines(ofKind:kind)
            return
        }
        let pulses = real.filter { $0.date >= today && $0.pulse != nil }
        let nightly = SleepNight.stages(real,morning:today,now:now)
        let snapshot = Self(day:today,pulse:pulses.suffix(12).compactMap(\.pulse),
                            steps:DailySeries.stepsToday(real,now:now).values.last ?? nil,
                            sleep:nightly.map { $0.light+$0.deep })
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let attributes: [String:Any] = [kSecValueData as String:data,
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary,attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attributes) { _, new in new } as CFDictionary,nil)
        }
        if status == errSecSuccess { WidgetCenter.shared.reloadTimelines(ofKind:kind) }
    }
    #endif
}
