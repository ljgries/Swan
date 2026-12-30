import SwiftUI
import WidgetKit

struct SwanEntry: TimelineEntry {
    let date: Date
    let data: SwanSummary?
}

struct SwanProvider: TimelineProvider {
    func placeholder(in context:Context) -> SwanEntry {
        let now = Date()
        return SwanEntry(date:now,data:SwanSummary(day:now,pulse:[64,66,65,68,72,71,68,67,70],steps:4712,sleep:453))
    }
    func getSnapshot(in context:Context,completion:@escaping(SwanEntry)->Void) {
        completion(context.isPreview ? placeholder(in:context) : SwanEntry(date:Date(),data:SwanSummary.read()))
    }
    func getTimeline(in context:Context,completion:@escaping(Timeline<SwanEntry>)->Void) {
        let now = Date()
        let data = SwanSummary.read()
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.dateInterval(of:.minute,for:now)?.start ?? now
        // Precompute minute poses, with extra coverage if iOS defers a reload.
        let entries = (0..<90).map { i in
            let date = i == 0 ? now : start.addingTimeInterval(Double(i)*60)
            return SwanEntry(date:date,data:data.flatMap { calendar.isDate($0.day,inSameDayAs:date) ? $0 : nil })
        }
        completion(Timeline(entries:entries,policy:.after(start.addingTimeInterval(3600))))
    }
}

@main struct SwanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:SwanSummary.kind,provider:SwanProvider()) { entry in
            LakeGlance(entry:entry)
        }
        .configurationDisplayName("Swan")
        .description("The body marks the hour and the beak marks the minute. The chart shows recent pulse readings.")
        .supportedFamilies([.systemSmall,.systemMedium])
        .contentMarginsDisabled()
    }
}

struct LakeGlance: View {
    let entry:SwanEntry
    @Environment(\.widgetFamily) var family
    @Environment(\.widgetRenderingMode) var mode
    @Environment(\.dynamicTypeSize) var type
    @Environment(\.redactionReasons) var reasons
    var body:some View {
        let data = entry.data.flatMap { Calendar.current.isDate($0.day,inSameDayAs:entry.date) ? $0 : nil }
        let face = SwanFace(summary:data,wide:family == .systemMedium,date:entry.date)
        Group {
            if #available(iOS 18.0,*), mode == .accented, reasons.isEmpty {
                SwanFace(summary:data,wide:family == .systemMedium,date:entry.date,layer:.clock)
                    .background {
                        GeometryReader { proxy in
                            let still = SwanFace(summary:data,wide:family == .systemMedium,date:entry.date,layer:.still)
                            if let cg = image(still,size:proxy.size) {
                                Image(decorative:cg,scale:2)
                                    .resizable().widgetAccentedRenderingMode(.fullColor)
                            } else { still }
                        }
                    }
                    .accessibilityRepresentation { face }
                    .privacySensitive()
            } else { face }
        }.containerBackground(for:.widget) { LakeBackdrop() }
    }
    @MainActor private func image<V:View>(_ view:V,size:CGSize) -> CGImage? {
        guard size.width > 0 && size.height > 0 else { return nil }
        let renderer = ImageRenderer(content:view.frame(width:size.width,height:size.height)
            .background(LakeBackdrop()).environment(\.dynamicTypeSize,type).environment(\.colorScheme,.dark))
        renderer.scale = 2
        return renderer.cgImage
    }
}
