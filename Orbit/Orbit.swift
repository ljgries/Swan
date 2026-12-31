import SwiftUI
import MetalKit
import CoreBluetooth
import UniformTypeIdentifiers

#if os(iOS) && !targetEnvironment(simulator)
import BackgroundTasks
import UIKit

@MainActor final class TrackingDelegate: NSObject, UIApplicationDelegate {
    static let radio = Radio()
    static let identifier = (Bundle.main.bundleIdentifier ?? "com.example.OrbitRing") + ".refresh"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            MainActor.assumeIsolated {
                Self.schedule()
                let work = Task { @MainActor in
                    Self.radio.resumeTracking()
                    for _ in 0..<22 {
                        try? await Task.sleep(for:.seconds(1))
                        if Task.isCancelled || (Self.radio.ready && !Self.radio.busy) { break }
                    }
                    task.setTaskCompleted(success: Self.radio.ready && !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
        Self.radio.resumeTracking()
        Self.schedule()
        return true
    }
    static func schedule() {
        guard radio.autoSync, UserDefaults.standard.string(forKey:"lastRing") != nil else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier:identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow:15*60)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { print("Background refresh unavailable: \(error)") }
    }
}
#endif

@main struct OrbitApp: App {
    #if os(iOS) && !targetEnvironment(simulator)
    @UIApplicationDelegateAdaptor(TrackingDelegate.self) private var delegate
    #endif
    var body: some Scene {
        WindowGroup { Dashboard() }
    }
}

// Render reflected sky from a distorted wave field. Static grain is in screen
// space so the fine texture never scintillates as the reflections change.
private let lakeSource = """
#include <metal_stdlib>
using namespace metal;
vertex float4 lakeVertex(uint id [[vertex_id]]) {
    return float4(id==1 ? 3.0 : -1.0, id==2 ? 3.0 : -1.0,0,1);
}
float hashLake(float2 p) {
    float3 q = fract(float3(p.xyx)*float3(0.1031,0.1030,0.0973));
    q += dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float swell(float2 p) {
    float2 i=floor(p),f=fract(p);
    f=f*f*(3.-2.*f);
    return mix(mix(hashLake(i),hashLake(i+float2(1,0)),f.x),
               mix(hashLake(i+float2(0,1)),hashLake(i+1.),f.x),f.y);
}
fragment float4 lakeFragment(float4 position [[position]], constant float4 *args [[buffer(0)]]) {
    float2 uv = position.xy/args[0].xy;
    float t=args[0].z;
    float2 p=float2(uv.x,uv.y*args[0].y/args[0].x);
    float2 dir=float2(cos(t*0.7),sin(t*0.7));
    float2 q=p*float2(2.35,10.8);
    q.y += 0.32*sin(3.4*p.x+6.3*p.y+t)+0.26*sin(7.3*p.x-5.1*p.y-0.56*t);
    q.x += 0.19*sin(11.*p.y+t);
    float a=swell(q+0.53*dir);
    float b=swell(q*1.74-0.33*dir+4.7);
    q.y += (a-0.5)*1.18+(b-0.5)*0.55;
    q += 0.18*swell(q*3.8+dir*0.52)+0.048*swell(q*9.4-dir*0.3);
    float n=swell(q*float2(1.3,2.1)+dir*0.52+2.2);
    float h = 0.56*n+0.29*b+0.15*a+0.05*(swell(q*5.5+dir)-0.5);
    float edge=1.-smoothstep(0.06,0.205,uv.y);
    float bank=smoothstep(0.60,0.88,uv.y);
    float nearBird=smoothstep(0.52,0.94,uv.x)*exp(-13.*abs(uv.y-0.29));
    float exposure=0.14+0.46*edge+0.23*bank+0.31*nearBird;
    float3 deep=float3(0.027,0.064,0.063);
    float3 green=float3(0.09,0.147,0.123);
    float3 sky=float3(0.135,0.272,0.34);
    float3 pearl=float3(0.72,0.745,0.68);
    float3 col=mix(deep,green,smoothstep(0.14,0.77,a)*0.88);
    col+=float3(0.008,0.022,0.035)*edge;
    col=mix(col,sky,exposure*smoothstep(0.4,0.68,h));
    col=mix(col,pearl,exposure*(0.42+0.48*a)*smoothstep(0.657,0.716,h));
    col+=exposure*float3(0.085,0.09,0.095)*smoothstep(0.75,0.83,h);
    col+=float3(0.04,0.115,0.128)*exp(-5.*distance(uv,float2(0.73,0.28)));
    col+=float3(0.040,0.060,0.067)*exp(-6.*abs(uv.y-0.78));
    col+=0.061*(hashLake(position.xy)-0.5);
    return float4(col,1);
}
"""

private final class LakeView: MTKView {
    private static let gpu = MTLCreateSystemDefaultDevice()
    private static let pipeline: MTLRenderPipelineState? = {
        guard let gpu else { return nil }
        do {
            let library = try gpu.makeLibrary(source:lakeSource,options:nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name:"lakeVertex")
            descriptor.fragmentFunction = library.makeFunction(name:"lakeFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try gpu.makeRenderPipelineState(descriptor:descriptor)
        } catch {
            print("Lake renderer unavailable",error)
            return nil
        }
    }()
    private static let queue = gpu?.makeCommandQueue()
    var still = false
    init() {
        super.init(frame:.zero,device:Self.gpu)
        preferredFramesPerSecond = 20
        clearColor = MTLClearColorMake(0.04,0.11,0.12,1)
        isPaused = true
    }
    required init(coder:NSCoder) { fatalError("Programmatic view") }
    override func draw(_ rect:CGRect) {
        guard let pass = currentRenderPassDescriptor,let target = currentDrawable,
              let buffer = Self.queue?.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor:pass) else { return }
        if let pipeline = Self.pipeline {
            let now = Date()
            let t = still ? 0 : now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:200 * .pi)/10
            let viewport = SIMD4<Float>(Float(drawableSize.width),Float(drawableSize.height),Float(t),0)
            let values = [viewport]
            encoder.setRenderPipelineState(pipeline)
            values.withUnsafeBytes { bytes in
                encoder.setFragmentBytes(bytes.baseAddress!,length:bytes.count,index:0)
            }
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        }
        encoder.endEncoding()
        buffer.present(target)
        buffer.commit()
    }
}

#if os(iOS)
private typealias LakeRepresentable = UIViewRepresentable
#else
private typealias LakeRepresentable = NSViewRepresentable
#endif
private struct WaterSurface: LakeRepresentable {
    let paused:Bool
    let still:Bool
    private func update(_ view:LakeView) {
        view.still = still
        view.isPaused = paused
        view.enableSetNeedsDisplay = paused
        if paused {
            #if os(iOS)
            view.setNeedsDisplay()
            #else
            view.needsDisplay = true
            #endif
        }
    }
    #if os(iOS)
    func makeUIView(context:Context) -> LakeView { LakeView() }
    func updateUIView(_ view:LakeView,context:Context) { update(view) }
    #else
    func makeNSView(context:Context) -> LakeView { LakeView() }
    func updateNSView(_ view:LakeView,context:Context) { update(view) }
    #endif
}

private struct LightField: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.scenePhase) private var phase
    let visible:Bool
    private var suppressLight: Bool {
        #if targetEnvironment(simulator)
        solid || CommandLine.arguments.contains("--opaque-preview")
        #else
        solid
        #endif
    }

    var body: some View {
        ZStack {
            OrbitPalette.canvas
            if !suppressLight {
                WaterSurface(paused:still || !visible || phase != .active,still:still)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

#if os(iOS)
import UIKit

// Observe horizontal touches without a competing pan recognizer.
// The enclosing scroll view cancels delivery when it starts scrolling.
private struct ChartTouch: UIViewRepresentable {
    var select: (CGFloat,CGFloat) -> Void

    final class Surface: UIView {
        var select: ((CGFloat,CGFloat) -> Void)?
        private var start = CGPoint.zero
        private var horizontal: Bool?
        override func touchesBegan(_ touches:Set<UITouch>, with event:UIEvent?) {
            guard let touch = touches.first else { return }
            start = touch.location(in:self)
            horizontal = nil
        }
        override func touchesMoved(_ touches:Set<UITouch>, with event:UIEvent?) {
            guard let point = touches.first?.location(in:self) else { return }
            let dx = abs(point.x-start.x), dy = abs(point.y-start.y)
            if horizontal == nil, max(dx,dy) >= 6 { horizontal = dx > dy }
            if horizontal == true { select?(point.x,bounds.width) }
        }
        override func touchesEnded(_ touches:Set<UITouch>, with event:UIEvent?) {
            guard horizontal != false, let point = touches.first?.location(in:self) else { return }
            select?(point.x,bounds.width)
        }
    }
    func makeUIView(context:Context) -> Surface { Surface(frame:.zero) }
    func updateUIView(_ view:Surface,context:Context) { view.select = select }
    static func dismantleUIView(_ view:Surface,coordinator:()) { view.select = nil }
}
#endif

private struct FlowGraph: View {
    var values:[Int?]
    var days:[Date]
    var tint:Color
    @Binding var focus:Int
    var intraday = false
    var compact = false
    var format: (Int) -> String = { $0.formatted() }
    var name = "Daily chart"
    var nights = false
    @Environment(\.dynamicTypeSize) private var typeSize

    // The intraday domain is the whole local day, including DST transitions.
    private var positions: [Double] {
        if !intraday && days.count > 7 {
            return days.indices.map { 0.065 + 0.87 * Double($0)/Double(days.count-1) }
        }
        if !intraday { return days.indices.map { (Double($0)+0.5)/Double(days.count) } }
        guard let first = days.first else { return [] }
        let axis = LocalDayAxis(first)
        return days.map { 0.08 + 0.84 * axis.fraction($0) }
    }
    private func nearest(_ x: CGFloat, width: CGFloat) -> Int {
        let xs = positions
        let fraction = x / max(1,width)
        return xs.indices.min { abs(xs[$0]-fraction) < abs(xs[$1]-fraction) } ?? 0
    }
    private func timeLabel(_ i:Int) -> String {
        guard let first = days.first else { return "" }
        if i == 4 { return "24:00" }
        let parts = Calendar.current.dateComponents([.hour,.minute],from:LocalDayAxis(first).tick(i))
        return String(format:"%02d:%02d",parts.hour ?? 0,parts.minute ?? 0)
    }
    var body: some View {
        GeometryReader { geo in
            let xs = positions
            let numbers = values.compactMap { $0 }
            let lo = numbers.min() ?? 0, hi = numbers.max() ?? 0
            let coords = values.indices.map { i -> CGPoint in
                let fraction = hi == lo ? 0.5 : Double((values[i] ?? lo)-lo)/Double(hi-lo)
                return CGPoint(x:xs[i]*geo.size.width,y:compact ? 8+(1-fraction)*(geo.size.height-16) : 25+(1-fraction)*(geo.size.height-80))
            }
            let point = coords[focus]
            Canvas { g, size in
                let floor = size.height - (compact ? 0 : 26)
                let guide = Path { line in
                    line.move(to:CGPoint(x:0,y:floor))
                    line.addLine(to:CGPoint(x:size.width,y:floor))
                }
                if !compact {
                    g.stroke(guide,with:.color(.white.opacity(0.12)),lineWidth:0.5)
                }
                var run:[CGPoint] = []
                for i in 0...values.count {
                    if i < values.count && values[i] != nil { run.append(coords[i]); continue }
                    guard let first = run.first, let last = run.last else { continue }
                    var path = Path()
                    let x0 = !intraday && run.count > 1 && first == coords.first ? 0:first.x
                    let x1 = !intraday && run.count > 1 && last == coords.last ? size.width:last.x
                    path.move(to:CGPoint(x:x0,y:first.y))
                    path.addLine(to:first)
                    // Keep extrema flat and let the slope flow through intermediate readings.
                    func slope(_ i:Int) -> CGFloat {
                        guard i > 0, i+1 < run.count else { return 0 }
                        let a = run[i-1], b = run[i], c = run[i+1]
                        let left = (b.y-a.y)/max(b.x-a.x,0.001)
                        let right = (c.y-b.y)/max(c.x-b.x,0.001)
                        guard left*right > 0 else { return 0 }
                        return 2*left*right/(left+right)
                    }
                    for i in run.indices.dropFirst() {
                        let p = run[i-1], q = run[i]
                        let dx = (q.x-p.x)/3
                        path.addCurve(to:q,control1:CGPoint(x:p.x+dx,y:p.y+dx*slope(i-1)),
                                      control2:CGPoint(x:q.x-dx,y:q.y-dx*slope(i)))
                    }
                    path.addLine(to:CGPoint(x:x1,y:last.y))
                    var area = path
                    area.addLine(to:CGPoint(x:x1,y:floor+25))
                    area.addLine(to:CGPoint(x:x0,y:floor+25))
                    area.closeSubpath()
                    g.fill(area,with:.linearGradient(Gradient(colors:[.white.opacity(0.17),.white.opacity(0.055),.clear]),
                                                      startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
                    g.stroke(path,with:.color(.white),style:StrokeStyle(lineWidth:compact ? 1.5 : 2,lineCap:.round,lineJoin:.round))
                    let radius: CGFloat = compact || values.count > 14 ? 1.8 : 2.8
                    for p in run where run.count <= 32 {
                        g.fill(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:2*radius,height:2*radius)),with:.color(.white))
                    }
                    run = []
                }
                if !compact && values[focus] != nil {
                    var cursor = Path()
                    cursor.move(to:point)
                    cursor.addLine(to:CGPoint(x:point.x,y:floor))
                    g.stroke(cursor,with:.linearGradient(Gradient(colors:[.white.opacity(0.72),tint.opacity(0.12)]),
                              startPoint:point,endPoint:CGPoint(x:point.x,y:floor)),lineWidth:1)
                }
            }
            if !compact && values[focus] != nil {
                Circle().fill(.white).frame(width:8,height:8)
                    .padding(10)
                    .background(RadialGradient(colors:[tint.opacity(0.16),ink.opacity(0.60)],center:.center,startRadius:0,endRadius:14),in:Circle())
                    .floating(Circle(),tint:tint)
                    .overlay(Circle().stroke(LinearGradient(colors:[.white,tint.opacity(0.5)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1.3))
                    .position(point)
            }
            if values.compactMap({$0}).isEmpty {
                Text("No readings for these dates").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if !compact {
            HStack(spacing:0) {
                if typeSize.isAccessibilitySize, let first = days.first, let last = days.last {
                    let a = nights ? SleepNight.evening(first) : first
                    let b = nights ? SleepNight.evening(last) : last
                    Text(intraday ? timeLabel(0) : a.formatted(.dateTime.month(.abbreviated).day()))
                    Spacer()
                    if intraday || first != last {
                        Text(intraday ? timeLabel(4) : b.formatted(.dateTime.month(.abbreviated).day()))
                    }
                } else if intraday {
                    ForEach(0..<5,id:\.self) { i in
                        if i > 0 { Spacer(minLength:0) }
                        Text(timeLabel(i)).font(.caption.weight(.medium)).monospacedDigit()
                            .foregroundStyle(.white.opacity(0.88))
                    }
                } else if days.count > 7 {
                    ForEach(0..<5,id:\.self) { tick in
                        let i = Int((Double(days.count-1)*Double(tick)/4).rounded())
                        if tick > 0 { Spacer(minLength:0) }
                        Text((nights ? SleepNight.evening(days[i]) : days[i]).formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption.weight(.medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.72).foregroundStyle(.white.opacity(0.88))
                    }
                } else {
                ForEach(days.indices,id:\.self) { i in
                    Text((nights ? SleepNight.evening(days[i]) : days[i]).formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(i == focus ? .bold : .medium))
                        .foregroundStyle(i == focus ? tint : .white.opacity(0.78))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .shadow(color:ink.opacity(0.65),radius:2,y:1)
                        .frame(maxWidth:.infinity)
                }
                }
            }.font(.caption.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal,typeSize.isAccessibilitySize || intraday || days.count > 7 ? 14 : 0)
                .frame(width:geo.size.width).position(x:geo.size.width/2,y:geo.size.height-(typeSize.isAccessibilitySize ? 13 : 10))
            }
        }
        .contentShape(Rectangle())
        .overlay {
            #if os(iOS)
            ChartTouch { x,width in focus = nearest(x,width:width) }
            #else
            GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { point in focus = nearest(point.x,width:g.size.width) }
                    .simultaneousGesture(DragGesture(minimumDistance:20).onChanged { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        focus = nearest(drag.location.x,width:g.size.width)
                    })
            }
            #endif
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(name)
        .accessibilityValue((nights ? SleepNight.label(days[focus]) : days[focus].formatted(date:.abbreviated,time:intraday ? .shortened : .omitted)) + ", " + (values[focus].map(format) ?? "No reading"))
        .accessibilityAdjustableAction { direction in focus = max(0,min(values.count-1,focus+(direction == .increment ? 1 : -1))) }
        .sensoryFeedback(.selection,trigger:focus)
    }
}

private extension View {
    @ViewBuilder func floating<S:Shape>(_ shape:S, tint:Color = .white) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26,macOS 26,*) {
            self.glassEffect(.clear.tint(tint.opacity(0.055)),in:shape)
                .overlay(shape.stroke(LinearGradient(colors:[.white.opacity(0.44),.white.opacity(0.04),.white.opacity(0.26)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.8).allowsHitTesting(false))
        } else {
            self.background(.thinMaterial,in:shape)
        }
        #else
        self.background(.thinMaterial,in:shape)
        #endif
    }
}

private extension View {
    @ViewBuilder func controlGlass(interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.clear.interactive(interactive), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.2),lineWidth:0.7).allowsHitTesting(false))
        } else {
            legacyGlass()
        }
        #else
        legacyGlass()
        #endif
    }

    private func legacyGlass() -> some View {
        self.background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(LinearGradient(colors:[.white.opacity(0.38), .white.opacity(0.05), .white.opacity(0.14)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.8))
    }

}

private struct ActionStyle: ButtonStyle {
    var tint: Color = OrbitPalette.pearl
    var filled = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.bold()).multilineTextAlignment(.center).padding(.vertical,6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(filled ? ink : tint)
            .background(filled ? tint : tint.opacity(0.12), in: Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

private enum Page: String, CaseIterable {
    case overview = "Overview", trends = "Trends", ring = "Ring"
    var icon: String {
        switch self {
        case .overview: "circle.circle"
        case .trends: "chart.xyaxis.line"
        case .ring: "slider.horizontal.3"
        }
    }
}

struct Dashboard: View {
    #if os(iOS) && !targetEnvironment(simulator)
    @StateObject private var radio = TrackingDelegate.radio
    #else
    @StateObject private var radio = Radio()
    #endif
    @Environment(\.scenePhase) private var phase
    @AppStorage("goal") private var goal = 8000
    @AppStorage("activityGoal") private var activityGoal = 30
    @AppStorage("sleepGoal") private var sleepGoal = 480
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var typeSize
    #if targetEnvironment(simulator) || ORBIT_DEMO
    @State private var chartMetric:Metric = CommandLine.arguments.contains("--sleep") ? .sleep : CommandLine.arguments.contains("--pulse") ? .pulse : .steps
    #else
    @State private var chartMetric = Metric.steps
    #endif
    @State private var focus = 6
    @State private var weekOffset = 0
    #if targetEnvironment(simulator) || ORBIT_DEMO
    @State private var selectedMetric:Metric = CommandLine.arguments.contains("--sleep") ? .sleep : .steps
    #else
    @State private var selectedMetric = Metric.steps
    #endif
    @State private var trendPeriod = CommandLine.arguments.contains("--today") ? 1 : CommandLine.arguments.contains("--month") ? 30 : 7
    @State private var trendAnchor: Date?
    @State private var trendSelection: Date?
    @State private var trendRoute = UUID()
    @State private var calendarDay = Calendar.current.startOfDay(for: Date())

    private func openTrends(_ metric:Metric, day:Date? = nil, end:Date? = nil) {
        selectedMetric = metric
        let today = day.map { metric.nightly || Calendar.current.isDateInToday($0) } ?? false
        trendPeriod = today ? 1 : 7
        trendAnchor = metric.nightly && day != nil ? nil : end.flatMap { Calendar.current.isDateInToday($0) ? nil : $0 }
        trendSelection = metric.nightly ? day : (today ? nil : day)
        trendRoute = UUID()
        page = .trends
    }
    @AppStorage("miles") private var miles = false
    #if targetEnvironment(simulator) || ORBIT_DEMO
    @State private var page:Page = CommandLine.arguments.contains("--trends") ? .trends :
        CommandLine.arguments.contains("--ring") ? .ring : .overview
    #else
    @State private var page = Page.overview
    #endif
    @State private var showHistory = false
    @State private var erase = false
    @State private var exporting = false
    @State private var document: CSVFile?
    @State private var exportError: String?

    private func screen(_ item: Page) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                #if os(macOS)
                header
                #endif
                if let message = radio.archiveError {
                    VStack(alignment:.leading,spacing:8) {
                        Label("Local history",systemImage:"exclamationmark.triangle").font(.headline)
                        Text(message).font(.subheadline)
                        Button("Try again") { radio.retryArchive() }.disabled(radio.busy).frame(minHeight:44)
                    }.panel()
                }
                switch item {
                case .overview: overview
                case .trends: Trends(calendarDay:calendarDay,history: radio.chartHistory, miles: miles, goal: goal, metric:$selectedMetric, days:$trendPeriod, anchor:$trendAnchor, selection:$trendSelection)
                case .ring: settings
                }
            }.padding(.horizontal, 18).padding(.vertical, 14)
            #if os(macOS)
            Color.clear.frame(height:80).accessibilityHidden(true)
            #endif
        }
        .mask {
            LinearGradient(stops:[.init(color:.black,location:0.987),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
        }
        .id(item == .trends ? trendRoute.uuidString : item.rawValue)
        .background { LightField(visible:page == item) }
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            TabView(selection:$page) {
                ForEach(Page.allCases,id:\.self) { item in
                    NavigationStack {
                        screen(item)
                        .navigationTitle(item == .overview ? "Swan" : item.rawValue)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            if item == .trends {
                                ToolbarItem(placement:.principal) {
                                    MetricMenu(metric:$selectedMetric,selection:$trendSelection,anchor:$trendAnchor,days:trendPeriod)
                                }
                            }
                            if item == .overview {
                                ToolbarItem(placement:.principal) {
                                    Text("Swan").font(.system(.title2,design:.serif,weight:.medium)).italic()
                                }
                                if radio.ready {
                                    ToolbarItem(placement:.topBarLeading) {
                                        Button { radio.refresh() } label: {
                                            if radio.busy { ProgressView() }
                                            else { Image(systemName:"arrow.clockwise") }
                                        }.disabled(radio.busy || !radio.canRecord).accessibilityLabel("Sync ring")
                                    }
                                }
                            }
                            if item != .ring {
                                ToolbarItem(placement:.topBarTrailing) {
                                    Button { page = .ring } label: {
                                        #if targetEnvironment(simulator)
                                        Text("Sample data")
                                        #else
                                        HStack(spacing:5) {
                                            Image(systemName:radio.ready ? "circle.inset.filled" : "circle.dashed")
                                                .foregroundStyle(radio.ready ? OrbitPalette.pearl : Color.secondary)
                                            Text((radio.ready ? radio.battery : nil).map { "\($0)%" } ?? (radio.ready ? "Connected" : radio.selected == nil ? "Offline" : "Connecting"))
                                        }
                                        #endif
                                    }.font(.annotation).accessibilityHint("Open ring settings")
                                }
                            }
                        }
                    }.tabItem {
                        if item == .overview { Label(item.rawValue,image:"OrbitTab") }
                        else { Label(item.rawValue,systemImage:item.icon) }
                    }.tag(item)
                }
            }
            #else
            screen(page).id(page).overlay(alignment:.bottom) { navigation }
            #endif
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .background(ink.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(OrbitPalette.pearl)
        #if targetEnvironment(simulator)
        .task {
            guard CommandLine.arguments.contains("--lighting-preview"), !still else { return }
            for metric in [Metric.pulse, .sleep, .steps] {
                do { try await Task.sleep(for:.seconds(4)) } catch { return }
                chartMetric = metric
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in
            calendarDay = Calendar.current.startOfDay(for:Date())
        }
        .onChange(of: phase) { _, value in
            if value == .active { calendarDay = Calendar.current.startOfDay(for:Date()) }
            #if os(iOS) && !targetEnvironment(simulator)
            if value == .active { radio.resumeTracking() }
            if value == .background { TrackingDelegate.schedule() }
            #endif
        }
        .confirmationDialog("Delete this ring’s local readings?", isPresented: $erase, titleVisibility: .visible) {
            Button("Delete readings", role: .destructive) { radio.eraseHistory() }
        } message: { Text("This removes \(radio.history.count) local records. Data on your ring stays intact. This cannot be undone.") }
        .fileExporter(isPresented: $exporting, document: document,
                      contentType: .commaSeparatedText, defaultFilename: "Swan-" + String(Date().ISO8601Format().prefix(10))) { result in
            document = nil
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t save CSV", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 456, minHeight: 560, idealHeight: 810)
        #endif
    }

    private var header: some View {
        HStack(spacing:8) {
            HStack(spacing:8) {
                #if os(iOS)
                Image("OrbitMark").resizable().frame(width:35,height:35)
                    .clipShape(RoundedRectangle(cornerRadius:9,style:.continuous))
                #else
                Image("Orbit").resizable().frame(width:35,height:35)
                    .clipShape(RoundedRectangle(cornerRadius:9,style:.continuous))
                #endif
                Text("Swan").font(.system(.title2,design:.rounded,weight:.bold)).tracking(-0.5)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.frame(minHeight:44).foregroundStyle(.white)
                .accessibilityElement(children:.combine).accessibilityAddTraits(.isHeader)
            Spacer()
            if radio.ready && page == .overview {
                Button { radio.refresh() } label: {
                    Group {
                        if radio.busy { ProgressView().controlSize(.small) }
                        else { Image(systemName:"arrow.clockwise").font(.body.weight(.medium)) }
                    }.frame(width:44,height:44).controlGlass(interactive:true)
                }.buttonStyle(.plain).disabled(radio.busy || !radio.canRecord)
                    .accessibilityLabel("Sync ring").accessibilityValue(radio.status)
            }
            Button { page = .ring } label: {
                HStack(spacing: 6) {
                    #if targetEnvironment(simulator) || ORBIT_DEMO
                    Label("Sample data",systemImage:"iphone")
                    #else
                    Circle().fill(radio.ready ? OrbitPalette.pearl : Color.secondary).frame(width: 7, height: 7)
                    Text(radio.ready ? "Connected" : radio.selected != nil ? "Connecting" : "Offline")
                    if let battery = radio.battery {
                        Text("\(battery)%").foregroundStyle(battery < 15 ? coral : OrbitPalette.pearl)
                    }
                #endif
                }.font(.annotation).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.78)
                    .padding(.horizontal,14).frame(minHeight:44).controlGlass(interactive:true)
            }.buttonStyle(.plain).accessibilityHint("Open ring settings")
        }
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            ForEach(Page.allCases, id: \.self) { item in
                Button { withAnimation(.snappy) { page = item } } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon).font(.headline)
                        Text(item.rawValue).font(.caption.weight(.semibold))
                    }.frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(page == item ? OrbitPalette.pearl : Color.secondary)
                        .background(.white.opacity(page == item ? 0.12 : 0), in: Capsule())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }.padding(6).controlGlass().shadow(color:.black.opacity(0.32),radius:18,y:6)
            .padding(.horizontal,24).padding(.bottom,14)
    }

    @ViewBuilder private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if radio.busy || radio.scanning { ProgressView().controlSize(.small) }
                Text(radio.status).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if radio.selected != nil {
                    Button { radio.disconnect() } label: {
                        Text(radio.ready ? "Disconnect" : "Cancel")
                            .font(.chartLabel).frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(OrbitPalette.pearl)
                }
            }
            if radio.selected == nil {
                if let saved = radio.remembered {
                    Button {
                        radio.connect(saved)
                        if radio.selected != nil { page = .overview }
                    } label: {
                        Label("Reconnect saved ring",systemImage:"arrow.clockwise")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.plain).foregroundStyle(OrbitPalette.pearl)
                }
                ForEach(radio.found, id: \.identifier) { p in
                    Button {
                        radio.connect(p)
                        if radio.selected != nil { page = .overview }
                    } label: {
                        HStack {
                            Image(systemName: "dot.radiowaves.left.and.right")
                            Text(p.name ?? "Ring")
                            Spacer()
                            Text(String(p.identifier.uuidString.prefix(4))).font(.caption.monospaced())
                            Image(systemName: "chevron.right")
                        }.padding(.horizontal, 14).frame(minHeight: 48)
                            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
                Button {
                    radio.scan()
                } label: {
                    Label(radio.scanning ? "Scanning nearby" : "Scan for rings", systemImage: "wave.3.right")
                }.buttonStyle(ActionStyle(filled: true)).disabled(radio.scanning)
                #if os(iOS)
                if radio.permissionDenied, let url = URL(string:UIApplication.openSettingsURLString) {
                    Link("Open Bluetooth permissions",destination:url).frame(minHeight:44)
                }
                #endif
                Text("Close JRING and disconnect other devices. Wake the ring on its charger and keep it nearby.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if radio.measuring {
                Button("Stop measurement") { radio.stopMeasurement() }.buttonStyle(ActionStyle(tint: coral))
            }
        }.panel()
    }

    @ViewBuilder private var overview: some View {
        hero
        #if !targetEnvironment(simulator) && !ORBIT_DEMO
        if !radio.ready || radio.measuring { connection }
        #endif
        if chartMetric == .pulse {
            if radio.ready {
                AdaptiveRow {
                    sensor(oxygen:false)
                    sensor(oxygen:true)
                }
            }
            if radio.history.contains(where: { $0.reportedHRV != nil || $0.stress != nil || $0.fatigue != nil }) {
                estimates
            }
        } else if chartMetric == .steps && radio.ready {
            Button { radio.refreshSleep() } label: {
                Label("Sync active minutes",systemImage:"arrow.clockwise").frame(minHeight:44)
            }.buttonStyle(.plain).font(.chartLabel).disabled(radio.busy || !radio.canRecord)
        } else if chartMetric == .sleep && radio.ready {
            sleepActions
        }
    }

    private func goalCaption(_ value:Int, target:Int) -> String {
        let fraction = floor(100 * Double(value) / Double(max(1,target))) / 100
        return fraction.formatted(.percent.precision(.fractionLength(0))) + " of goal"
    }

    private func selectedReading(_ chosen:Int?,dayLabel:String,day:Date,end:Date,recorded:Int?,pulseStamp:Date?) -> some View {
            LakeHeader {
                Group {
                    if typeSize.isAccessibilitySize { Text(dayLabel.replacingOccurrences(of:"  ·  ",with:"\n")) }
                    else { Label(dayLabel,systemImage:symbol(chartMetric)) }
                }.font(.chartLabel).foregroundStyle(chartMetric.color)
                    .multilineTextAlignment(.center)
                Button { openTrends(chartMetric,day:day,end:end) } label: {
                    HStack(spacing:8) {
                        MetricHeadline(metric:chartMetric,number:chosen,miles:miles)
                        if !typeSize.isAccessibilitySize {
                            Image(systemName:"chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                        }
                    }.frame(minHeight:50).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Open " + chartMetric.rawValue + " trends")
                    .accessibilityValue(chosen.map { chartMetric.format($0,miles:miles) } ?? "No reading")
                if let n = recorded, chartMetric != .pulse {
                    let target = chartMetric == .sleep ? sleepGoal : goal
                    HStack(spacing:8) {
                        if !typeSize.isAccessibilitySize {
                        Gauge(value:min(1,Double(n)/Double(max(1,target)))) { EmptyView() }
                            .gaugeStyle(.accessoryLinearCapacity).tint(chartMetric.color)
                            .frame(width:62).accessibilityHidden(true)
                        }
                        Text(goalCaption(n,target:target)).font(.chartLabel).foregroundStyle(.primary.opacity(0.82))
                    }
                } else if chartMetric == .pulse, let pulseStamp {
                    Text(Calendar.current.isDateInToday(day) ? "Latest · " + pulseStamp.formatted(date:.omitted,time:.shortened) : "Daily average").font(.chartLabel).foregroundStyle(.secondary)
                }
            }
    }

    private var hero: some View {
        let now = Date()
        let cal = Calendar.current
        let last = chartMetric.nightly ? SleepNight.latest(radio.chartHistory,now:now) : calendarDay
        let through = cal.date(byAdding:.day,value:-7*weekOffset,to:last) ?? last
        let end = weekOffset == 0 ? now : cal.dateInterval(of:.day,for:through)?.end.addingTimeInterval(-1) ?? through
        let series = chartMetric.series(radio.chartHistory,count:7,end:end,through:through)
        let dates = series.dates
        let values = series.values
        let chosen = values[focus]
        let recorded = chartMetric.nightly ? chosen : chartMetric.series(radio.history.localCounters(),count:7,end:end,through:through).values[focus]
        let pulseStamp = radio.history.last { $0.pulse != nil && $0.date <= end && cal.isDate($0.date,inSameDayAs:dates[focus]) }?.date
        let selectedDay = Calendar.current.isDateInToday(dates[focus]) ? "Today" :
            dates[focus].formatted(.dateTime.weekday(.wide))
        let dayLabel = chartMetric.nightly ? "Night of " + SleepNight.label(dates[focus]) : selectedDay + "  ·  " + dates[focus].formatted(.dateTime.month(.abbreviated).day())
        return VStack(alignment:.leading,spacing:0) {
            GlassSelector(items:[Metric.steps,.pulse,.sleep],selection:$chartMetric,accent:chartMetric.color) { item in
                item == .steps ? "Movement" : item == .pulse ? "Pulse" : "Sleep"
            }
            selectedReading(chosen,dayLabel:dayLabel,day:dates[focus],end:end,recorded:recorded,pulseStamp:pulseStamp)
            if chartMetric == .sleep, let chosen {
                let morning = dates[focus]
                let blocks = radio.chartHistory.filter { $0.sleepMinutes != nil && $0.date <= end && $0.night == morning }
                let all = radio.history.filter { $0.sleepMinutes != nil && $0.date <= end && $0.night == morning }.compactMap(\.sleepMinutes).reduce(0,+)
                let windows = SleepNight.recordingWindows(blocks,morning:morning,now:end)
                if !windows.isEmpty {
                    VStack(alignment:.leading,spacing:4) {
                        SleepRecordingNote(windows:windows)
                        if all > chosen { Text("\(all-chosen) afternoon minutes counted separately") }
                    }.font(.footnote).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            FlowGraph(values:values,days:dates,tint:chartMetric.color,focus:$focus,format:{ chartMetric.format($0,miles:miles) },name:chartMetric.rawValue,nights:chartMetric.nightly)
                .frame(height:184).padding(.horizontal,-18)
                .id(chartMetric).transition(.opacity)
            HStack {
                Button { weekOffset += 1 } label: { Image(systemName:"chevron.left").frame(width:44,height:44).contentShape(Rectangle()) }
                    .accessibilityLabel("Previous week")
                Spacer()
                Button { weekOffset = 0; focus = 6 } label: {
                    Text((chartMetric.nightly ? SleepNight.evening(dates[0]) : dates[0]).formatted(.dateTime.month(.abbreviated).day())+"  –  "+dates[6].formatted(.dateTime.month(.abbreviated).day()))
                        .font(.chartLabel).frame(minHeight:44)
                }.accessibilityHint("Return to this week")
                Spacer()
                Button { weekOffset -= 1 } label: { Image(systemName:"chevron.right").frame(width:44,height:44).contentShape(Rectangle()) }
                    .disabled(weekOffset == 0).opacity(weekOffset == 0 ? 0.35:1)
                    .accessibilityLabel("Next week")
            }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.vertical,8)
            VStack(spacing:0) {
                ForEach(companions,id:\.self) { item in
                    let value = item.series(radio.chartHistory,count:7,end:end,through:through).values[focus]
                    Button { openTrends(item,day:dates[focus],end:end) } label: {
                        ReadingRow(title:item.rawValue,value:value.map { item == .activity ? "\($0) / \(activityGoal) min" : item.format($0,miles:miles) } ?? "—",
                                   symbol:symbol(item),accent:chartMetric.color)
                    }.buttonStyle(.plain)
                    if item != companions.last { Divider().padding(.leading,typeSize.isAccessibilitySize ? 0 : 42) }
                }
            }.padding(.vertical,6).padding(.horizontal,16)
                .shore(chartMetric.color)
        }
        .animation(still ? nil : .smooth(duration:0.25),value:chartMetric)
        .onAppear {
            if focus == 6, chosen == nil, radio.chartHistory.count > radio.history.count {
                focus = values.lastIndex(where: { $0 != nil }) ?? 6
            }
        }
        .onChange(of:weekOffset) { focus = 6 }
        .onChange(of:chartMetric) { _, metric in
            if metric.nightly && focus == 6 && chosen == nil {
                focus = values.lastIndex(where: { $0 != nil }) ?? 6
            }
        }
    }

    private var companions:[Metric] {
        switch chartMetric {
        case .sleep: return [.light,.deep]
        case .pulse: return [.oxygen]
        default: return [.activity,.distance,.energy]
        }
    }

    private func symbol(_ item:Metric) -> String {
        switch item {
        case .energy: return "flame"
        case .distance: return "point.topleft.down.to.point.bottomright.curvepath"
        case .pulse: return "heart"
        case .oxygen: return "drop"
        case .activity: return "figure.walk.motion"
        case .steps: return "figure.walk"
        case .light: return "cloud.moon"
        case .deep: return "moon.zzz"
        default: return "moon.stars"
        }
    }

    private var estimates: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ring estimates").font(.sectionTitle)
                Spacer()
                Text("Experimental").font(.caption.weight(.medium)).foregroundStyle(OrbitPalette.pearl)
            }
            ForEach([Metric.hrv, .stress, .fatigue], id: \.self) { metric in
                let value = radio.history.last { metric.value($0) != nil }.flatMap(metric.value)
                Button { openTrends(metric) } label: {
                    HStack(spacing: 12) {
                        Text(metric.rawValue).font(.subheadline)
                        Spacer()
                        Text(value.map { metric.format($0, miles: false) } ?? "—")
                            .font(.body.weight(.medium)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if metric != .fatigue { Divider() }
            }
            Text("These estimates come from oxygen checks. Their meaning and scales are unverified.")
                .font(.footnote).foregroundStyle(.secondary)
        }.panel(OrbitPalette.pearl)
    }

    private func sensor(oxygen: Bool) -> some View {
        let active = radio.measuring && radio.measuringOxygen == oxygen
        let metric: Metric = oxygen ? .oxygen : .pulse
        return Button {
            if active { radio.stopMeasurement() }
            else if oxygen { radio.toggleOxygen() }
            else { radio.togglePulse() }
        } label: {
            Label(active ? "Stop" : (oxygen ? "Check oxygen" : "Check pulse"),systemImage:symbol(metric))
                .frame(maxWidth:.infinity,minHeight:44)
        }.buttonStyle(.plain).font(.chartLabel).foregroundStyle(metric.color)
            .disabled((radio.busy || !radio.canRecord) && !active)
    }

    private var sleepActions: some View {
        AdaptiveRow {
            Button("Sync Night") { radio.refreshSleep() }.frame(maxWidth:.infinity,minHeight:44)
            Button("Import 7 Days") { radio.importWeek() }.frame(maxWidth:.infinity,minHeight:44)
        }.font(.chartLabel).buttonStyle(.plain).foregroundStyle(OrbitPalette.pearl).disabled(radio.busy || !radio.canRecord)
    }

    private var ringTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ring controls").font(.sectionTitle)
            Button { radio.locate() } label: {
                Label("Signal connected ring", systemImage: "dot.radiowaves.left.and.right")
                    .font(.chartLabel).frame(minHeight: 44)
            }.buttonStyle(.plain).foregroundStyle(OrbitPalette.pearl)
            Divider()
            LabeledContent("Ring heart rate", value:radio.scheduleConfirmed.map { $0 ? "Every 30 min" : "Off" } ?? "Unconfirmed")
                .font(.chartLabel)
            Divider()
            if let minutes = radio.latestMovementMinutes {
                LabeledContent("Ring-day active time",value:"\(minutes) min")
                    .font(.chartLabel).monospacedDigit()
                Text("Minutes with steps since midnight on the ring’s clock. The estimate updates about every 15 minutes.")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
            }
            LabeledContent("Stored samples", value: radio.rawCount.formatted())
                .font(.headline).monospacedDigit()
            Text("Stored values can repeat a single pulse reading. Swan keeps them out of heart rate averages.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Import stored samples") { radio.importRawHistory() }.disabled(!radio.canRecord).buttonStyle(ActionStyle(tint: OrbitPalette.pearl))
        }.panel().disabled(radio.busy)
    }

    private func goalLabel(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline).foregroundStyle(.white.opacity(0.84))
            Text(value).font(.body.weight(.medium)).monospacedDigit()
        }
    }

    @ViewBuilder private var settings: some View {
        #if !targetEnvironment(simulator) && !ORBIT_DEMO
        connection
        #endif
        if let ring = radio.selected {
            VStack(alignment: .leading, spacing: 12) {
                Text(ring.name ?? "Ring").font(.headline)
                if let last = radio.synced {
                    LabeledContent("Last activity sync", value:last.formatted(date:.abbreviated,time:.shortened))
                }
                LabeledContent("Firmware", value: radio.firmware ?? "—")
                LabeledContent("Signal", value: radio.signal.map { "\($0) dBm" } ?? "—")
                LabeledContent("Battery", value: radio.battery.map { "\($0)%" } ?? "—")
            }.font(.subheadline).panel()
        }
        VStack(alignment:.leading,spacing:14) {
            Text("Goals").font(.sectionTitle)
            Stepper(value: $sleepGoal, in: 240...720, step: 15) {
                goalLabel("Nightly sleep goal", Metric.sleep.format(sleepGoal, miles: false))
            }
            Divider()
            Stepper(value: $goal, in: 500...50000, step: 500) {
                goalLabel("Daily step goal", goal.formatted())
            }
            Divider()
            Stepper(value: $activityGoal, in: 5...720, step: 5) {
                goalLabel("Daily active time", "\(activityGoal) min")
            }
            Text("Each minute with recorded steps counts toward active time.")
                .font(.footnote).foregroundStyle(.secondary)
        }.padding(.horizontal,8).padding(.top,10)
        VStack(alignment:.leading,spacing:14) {
            Text("Tracking").font(.sectionTitle)
            LabeledContent("Distance") {
                Picker("Distance",selection:$miles) {
                Text("Kilometers").tag(false)
                Text("Miles").tag(true)
                }.labelsHidden().pickerStyle(.menu)
            }
            Divider()
            Toggle("Automatic tracking", isOn: $radio.autoSync)
                .tint(Color(red:0.36,green:0.53,blue:0.54))
            if radio.autoSync {
                DisclosureGroup("Tracking intervals") {
                    VStack(spacing:10) {
                        ForEach([("Activity","5 min"),("Heart rate","30 min"),("Sleep","3 hr"),
                                 ("Blood oxygen","4 hr"),("Stored samples","12 hr"),("Week import","Daily")],id:\.0) { row in
                            LabeledContent(row.0,value:row.1)
                        }
                    }.font(.subheadline).monospacedDigit().padding(.top,10)
                }.tint(OrbitPalette.pearl)
            }
            if let battery = radio.battery, battery <= 10 {
                Label("Charge your ring. Automatic pulse and oxygen requests from Swan are paused.",systemImage:"battery.0percent")
                    .font(.footnote).foregroundStyle(coral)
            }
            Text(radio.autoSync ? "Swan catches up when connected. Background timing depends on iOS." : "Connect your ring to sync manually or update its heart rate schedule.")
                .font(.footnote).foregroundStyle(.white.opacity(0.84))
        }.panel(OrbitPalette.pearl)
        if radio.ready { ringTools }
        VStack(alignment:.leading,spacing:8) {
            LabeledContent("Local history") {
                Text(radio.history.count.formatted()).foregroundStyle(.white.opacity(0.88))
            }.font(.sectionTitle).monospacedDigit()
            Divider()
            DisclosureGroup("Manage readings",isExpanded:$showHistory) {
            VStack(alignment:.leading,spacing:10) {
            if let first = radio.history.first, let last = radio.history.last {
                Text(first.date.formatted(date:.abbreviated,time:.omitted) + " – " + last.date.formatted(date:.abbreviated,time:.omitted))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            let blocks = radio.history.filter { $0.ringFrame?.first == 0x11 }
            let codes = blocks.flatMap { $0.ringFrame?.dropFirst(5) ?? Data() }
            if !radio.passiveOxygen.isEmpty {
                LabeledContent("Unrequested oxygen checks",value:radio.passiveOxygen.count.formatted())
                Text("Swan keeps the last 32 completed checks it received without making a request. These stay out of charts and CSV exports.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent("Sleep packets saved",value:blocks.count.formatted())
            if !blocks.isEmpty {
                LabeledContent("Without recognized stages",value:blocks.filter { $0.sleepMinutes == nil }.count.formatted())
                LabeledContent("Unidentified codes",value:codes.filter { $0 != 0 && $0 != 40 && $0 != 99 }.count.formatted())
            }
            Text("Older sleep totals may have no saved packets. CSV exports include personal readings and Bluetooth history. Keep them private.")
                .font(.footnote).foregroundStyle(.white.opacity(0.84))
            Button { document = CSVFile(text: radio.csv); exporting = true } label: {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }.buttonStyle(ActionStyle()).disabled(radio.history.isEmpty)
            Button("Delete local readings", role: .destructive) { erase = true }
                .font(.chartLabel).frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.plain).foregroundStyle(coral).disabled((radio.history.isEmpty && radio.passiveOxygen.isEmpty) || radio.busy || radio.archiveError != nil)
            }.padding(.top,12)
            }.tint(OrbitPalette.pearl).frame(minHeight:44)
        }.padding(18).shore(OrbitPalette.pearl)
    }
}

private struct CSVFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        text = String(decoding: data, as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

private enum Metric: String, CaseIterable {
    case hrv = "HRV estimate", stress = "Stress index", fatigue = "Fatigue index"
    case steps = "Steps", activity = "Active time", distance = "Distance", energy = "Energy", pulse = "Heart rate"
    case oxygen = "Blood oxygen", sleep = "Sleep", light = "Light sleep", deep = "Deep sleep", battery = "Battery"

    var color: Color { OrbitPalette.pearl }

    var nightly: Bool { self == .sleep || self == .deep || self == .light }
    var cumulative: Bool { self == .steps || self == .activity || self == .distance || self == .energy }

    func series(_ rows:[Reading], count:Int, end:Date, through:Date? = nil) -> DailySeries {
        if self == .activity { return DailySeries.activity(rows,count:count,end:end,through:through) }
        return DailySeries(rows,count:count,ending:end,nightly:nightly,steps:self == .steps,through:through,pulse:self == .pulse,value:value)
    }

    func value(_ row: Reading) -> Int? {
        switch self {
        case .hrv: row.reportedHRV
        case .stress: row.stress
        case .fatigue: row.fatigue
        case .activity: row.activeMinutes
        case .steps: row.steps
        case .distance: row.distance
        case .energy: row.calories
        case .pulse: row.pulse
        case .oxygen: row.oxygen
        case .battery: row.battery
        case .sleep: row.sleepMinutes
        case .light: row.lightMinutes
        case .deep: row.deepMinutes
        }
    }

    func format(_ value: Int, miles: Bool) -> String {
        switch self {
        case .hrv: return value.formatted()
        case .stress, .fatigue: return value.formatted()
        case .activity: return "\(value.formatted()) min"
        case .steps: return value.formatted()
        case .energy: return "\(value.formatted()) kcal"
        case .pulse: return "\(value) bpm"
        case .battery, .oxygen: return "\(value)%"
        case .sleep, .light, .deep: return "\(value / 60)h \(value % 60)m"
        case .distance:
            let amount = Double(value) / (miles ? 1609.344 : 1000)
            return amount.formatted(.number.precision(.fractionLength(2))) + (miles ? " mi" : " km")
        }
    }
}

private struct MetricHeadline: View {
    let metric: Metric
    let number: Int?
    let miles: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let formatted = number.map { metric.format($0,miles:miles) } ?? "—"
        let parts = formatted.split(separator:" ",maxSplits:1)
        let unit = metric == .steps ? "steps" : parts.count == 2 ? String(parts[1]) : nil
        let layout = AnyLayout(VStackLayout(alignment:.leading,spacing:1))
        layout {
            Text(metric.nightly ? formatted : String(parts.first ?? "—"))
                .font(.reading).monospacedDigit().contentTransition(.numericText())
                .dynamicTypeSize(max(typeSize,.accessibility2)).foregroundStyle(OrbitPalette.ivory)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.72)
            if !metric.nightly, let unit, number != nil {
                Text(unit).font(.chartLabel).foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.leading).accessibilityElement(children:.combine)
    }
}

private struct SleepRecordingNote: View {
    let windows: [SleepNight.RecordingWindow]
    var body: some View {
        ForEach(windows, id:\.span.start) { window in
            VStack(alignment:.leading,spacing:4) {
                Text("Ring blocks · \(window.span.start.formatted(date:.omitted,time:.shortened)) – \(window.span.end.formatted(date:.omitted,time:.shortened))")
                SleepGapNote(gaps:window.gaps)
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct SleepGapNote: View {
    let gaps: [DateInterval]
    var body: some View {
        if let gap = gaps.first {
            Group {
                if gaps.count == 1 {
                    Text("No sleep data · \(gap.start.formatted(date:.omitted,time:.shortened)) – \(gap.end.formatted(date:.omitted,time:.shortened))")
                } else {
                    let minutes = Int((gaps.reduce(0) { $0 + $1.duration } / 60).rounded())
                    Text("\(minutes) min without sleep data across \(gaps.count) gaps")
                }
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct NightBreakdown: View {
    let light: Int
    let deep: Int
    let selected:Metric
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            GeometryReader { proxy in
                let gap: CGFloat = light > 0 && deep > 0 ? 3 : 0
                let width = max(0,proxy.size.width-gap)
                HStack(spacing:gap) {
                    Capsule().fill(OrbitPalette.pearl.gradient).frame(width:width*CGFloat(light)/CGFloat(max(1,light+deep)))
                    Capsule().fill(OrbitPalette.pearl.opacity(0.42)).frame(width:width*CGFloat(deep)/CGFloat(max(1,light+deep)))
                }
            }.frame(height:9).accessibilityHidden(true)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:18))
            layout {
                if selected != .light { stage("Light sleep",light,OrbitPalette.pearl) }
                if selected != .deep { stage("Deep sleep",deep,OrbitPalette.pearl) }
            }
        }
    }
    private func stage(_ title:String,_ minutes:Int,_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.subheadline).foregroundStyle(color)
            Text((Double(minutes)/Double(max(1,light+deep))).formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.76))
            Text(Metric.sleep.format(minutes,miles:false)).font(.title3.weight(.medium)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityElement(children:.combine)
    }
}

private struct Sample: Identifiable {
    let id: Date
    let value: Int
}

private struct MetricMenu: View {
    @Binding var metric:Metric
    @Binding var selection:Date?
    @Binding var anchor:Date?
    let days:Int
    var body: some View {
        Menu {
            Picker("Metric", selection:Binding(get:{ metric },set:{ next in
                if metric.nightly != next.nightly || (days == 1 && !next.nightly) { selection = nil; anchor = nil }
                metric = next
            })) {
                ForEach(Metric.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
            }
        } label: {
            HStack(spacing:8) {
                Text(metric.rawValue).font(.headline)
                Image(systemName:"chevron.down.circle.fill").font(.footnote.bold()).foregroundStyle(metric.color)
            }.frame(minHeight:44)
        }.menuStyle(.button).buttonStyle(.plain).accessibilityHint("Select a different metric")
    }
}

private struct Trends: View {
    let calendarDay:Date
    let history: [Reading]
    let miles: Bool
    let goal: Int
    @Binding var metric: Metric
    @Binding var days: Int
    @Binding var anchor: Date?
    @Binding var selection: Date?
    @Environment(\.accessibilityReduceMotion) private var still

    @AppStorage("activityGoal") private var activityGoal = 30
    @AppStorage("sleepGoal") private var sleepGoal = 480
    @Environment(\.dynamicTypeSize) private var typeSize

    private func goalText(_ minutes:Int,day:Date) -> String {
        if minutes >= activityGoal { return "Goal met · \(activityGoal) min" }
        if Calendar.current.isDateInToday(day) { return "\(activityGoal-minutes) min left · \(activityGoal) min goal" }
        return "\(activityGoal-minutes) min below goal"
    }

    private var singleNight: Bool { metric.nightly && days == 1 }
    private var availableNights: [Date] {
        let now = Date()
        return Set(history.compactMap { row -> Date? in
            guard row.date <= now, row.sleepMinutes != nil else { return nil }
            return row.night
        }).sorted()
    }
    private var daily: Bool { metric.nightly || days > 1 }
    private func series(now:Date) -> DailySeries {
        if singleNight {
            let morning = selection ?? availableNights.last
            return metric.series(history,count:1,end:now,through:morning)
        }
        if daily {
            let through = anchor.map { Calendar.current.startOfDay(for:$0) }
            return metric.series(history,count:days,end:anchor ?? now,through:through)
        }
        if metric == .activity { return DailySeries.activity(history,count:1,end:now,intraday:true) }
        if metric == .steps { return DailySeries.stepsToday(history,now:now) }
        let start = Calendar.current.startOfDay(for:now)
        var readings = [Date:Int]()
        for row in history where row.date >= start && row.date <= now {
            if let n = metric.value(row) { readings[row.date] = n }
        }
        let dates = readings.keys.sorted()
        return DailySeries(dates:dates,values:dates.map { readings[$0] })
    }

    var body: some View {
        let graph = series(now:Date())
        let data = graph.dates.indices.compactMap { i in
            graph.values[i].map { Sample(id:graph.dates[i],value:$0) }
        }
        VStack(alignment: .leading, spacing: 16) {
            #if os(macOS)
            MetricMenu(metric:$metric,selection:$selection,anchor:$anchor,days:days)
            #endif
            GlassSelector(items:[1,7,30],selection:Binding(get:{ days },set:{ period in
                guard period != days else { return }
                if period == 1 {
                    selection = metric.nightly ? (selection ?? data.last?.id) : nil
                    anchor = nil
                } else if let picked = selection {
                    let cal = Calendar.current
                    let date = cal.startOfDay(for:picked)
                    let last = metric.nightly ? SleepNight.latest(history,now:Date()) : calendarDay
                    let age = cal.dateComponents([.day],from:date,to:last).day ?? 0
                    selection = date
                    anchor = age >= period ? cal.dateInterval(of:.day,for:date)?.end.addingTimeInterval(-1) : nil
                } else {
                    anchor = nil
                }
                days = period
            }),accent:metric.color) { period in
                metric.nightly ? (period == 1 ? "1 night" : "\(period) nights") : (period == 1 ? "Today" : "\(period) days")
            }
            if let anchor {
                Button { self.anchor = nil; selection = nil } label: {
                    Label("Through " + anchor.formatted(date:.abbreviated,time:.omitted) + " · Return to latest",
                          systemImage:"arrow.uturn.forward").font(.subheadline).frame(minHeight:44)
                }.buttonStyle(.plain).foregroundStyle(metric.color)
            }
            if singleNight, let current = graph.dates.first {
                nightNavigation(current)
            }
            if let latest = data.last {
                let index = graph.dates.firstIndex(of:selection ?? latest.id) ?? graph.dates.firstIndex(of:latest.id) ?? 0
                let current = graph.dates[index]
                let number = graph.values[index]
                VStack(alignment: .leading, spacing: 12) {
                    LakeHeader {
                        if !singleNight {
                            Text(metric.nightly ? SleepNight.label(current) : current.formatted(date:.abbreviated,time:daily ? .omitted : .shortened))
                                .font(.chartLabel).foregroundStyle(metric.color)
                        }
                        MetricHeadline(metric:metric,number:number,miles:miles)
                        if !singleNight {
                            if metric == .activity, let number {
                                Text(goalText(number,day:current))
                                    .font(.chartLabel)
                            } else if metric == .pulse && daily {
                                Text(Calendar.current.isDateInToday(current) ? "Latest reading" : "Daily average").font(.chartLabel)
                            } else {
                                Text(coverage(count:data.count)).font(.chartLabel).foregroundStyle(.primary.opacity(0.82))
                            }
                        }
                    }
                    if metric.nightly && days == 1 {
                        if let stages = SleepNight.stages(history,morning:current) {
                            VStack(alignment:.leading,spacing:14) {
                                NightBreakdown(light:stages.light,deep:stages.deep,selected:metric)
                                SleepRecordingNote(windows:SleepNight.recordingWindows(history,morning:current))
                                Divider()
                                HStack {
                                    Text(metric == .sleep ? "Nightly goal" : "Total asleep")
                                    Spacer()
                                    Text(Metric.sleep.format(metric == .sleep ? sleepGoal : stages.light+stages.deep,miles:false))
                                        .fontWeight(.semibold)
                                }.font(.subheadline).monospacedDigit()
                            }.padding(18).shore(OrbitPalette.pearl)
                        }
                    } else {
                        FlowGraph(values:graph.values,days:graph.dates,tint:metric.color,
                                  focus:Binding(get:{ index },set:{ if graph.dates.indices.contains($0) { selection = graph.dates[$0] } }),
                                  intraday:!daily,format:{ metric.format($0,miles:miles) },name:metric.rawValue,nights:metric.nightly)
                            .frame(height:184).padding(.horizontal,-18)
                            .id(metric.rawValue + String(days))
                        if data.count > 1 || (days == 1 && metric.cumulative) {
                            summary(data).padding(.horizontal,18).padding(.vertical,15).shore(metric.color)
                        }
                    }
                }
                DisclosureGroup("About these readings") {
                    Text(note).font(.footnote).foregroundStyle(.secondary).padding(.top,6)
                }.font(.subheadline).tint(.primary).frame(minHeight:44)
                if !singleNight && data.count > 1 {
                    DisclosureGroup("Other readings") {
                        ForEach(data.reversed().filter { $0.id != current }) { sample in
                            LabeledContent(metric.nightly ? SleepNight.label(sample.id) : sample.id.formatted(date:daily ? .abbreviated : .omitted,time:daily ? .omitted : .standard),
                                value:metric.format(sample.value,miles:miles))
                                .monospacedDigit().frame(minHeight:44)
                        }
                    }.font(.subheadline).tint(.primary).frame(minHeight:44)
                }
            } else {
                ContentUnavailableView {
                    Label("No \(metric.rawValue.lowercased()) data",systemImage:"chart.xyaxis.line")
                } description: {
                    Text(metric.nightly ? "No sleep stages were available for this period." : "Sync your ring or try a longer period.")
                } actions: {
                    if singleNight && !availableNights.isEmpty {
                        Button("Latest recorded night") { selection = nil }.frame(minHeight:44)
                    }
                    if days < 30 {
                        Button(metric.nightly ? (days == 1 ? "Show 7 nights" : "Show 30 nights") : (days == 1 ? "Show 7 days" : "Show 30 days")) {
                            selection = nil
                            anchor = nil
                            days = days == 1 ? 7 : 30
                        }.frame(minHeight:44)
                    }
                }
            }
        }
    }

    private func nightNavigation(_ current:Date) -> some View {
        let nights = availableNights
        let previous = nights.last { $0 < current }
        let next = nights.first { $0 > current }
        return HStack(spacing:8) {
            Button { selection = previous } label: {
                Image(systemName:"chevron.left").frame(width:44,height:44).contentShape(Rectangle())
            }.disabled(previous == nil).accessibilityLabel("Previous recorded night")
            Spacer(minLength:0)
            Button { selection = nil } label: {
                Text(SleepNight.label(current)).font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center).frame(minHeight:44)
            }.accessibilityHint("Jump to the latest recorded night")
            Spacer(minLength:0)
            Button { selection = next } label: {
                Image(systemName:"chevron.right").frame(width:44,height:44).contentShape(Rectangle())
            }.disabled(next == nil).accessibilityLabel("Next recorded night")
        }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.9))
    }

    private func coverage(count:Int) -> String {
        if metric.nightly { return days == 1 ? "1 night" : "\(count) of \(days) nights" }
        if daily && days > 1 { return "\(count) of \(days) days" }
        return count == 1 ? "1 reading" : "\(count) readings"
    }

    private var note: String {
        if [.hrv,.stress,.fatigue].contains(metric) {
            let index = metric == .hrv ? 8 : metric == .stress ? 6 : 5
            let recorded = history.filter { $0.starter != true }.compactMap { metric.value($0) }
            let range = recorded.min().flatMap { low in recorded.max().map { high in
                " Across \(recorded.count) saved checks, the raw value ranged from \(low) to \(high)."
            }} ?? ""
            return "Swan reads byte \(index) of the oxygen response (0x24, counting from zero). The name comes from a community decoder. The formula and units are unverified." + range
        }
        if metric == .activity { return "Each local minute with steps counts once. When the ring clock matches your phone, Swan also checks the ring’s 15-minute summary. Sync gaps may lower the total." }
        if metric == .pulse && daily { return "Past days show the average of the day’s recorded pulse readings, rounded to the nearest bpm. Today shows the latest reading. Stored sample blocks are excluded." }
        if metric == .energy || metric == .distance {
            return "The ring estimates this from activity. Swan carries the last total forward if the counters reset together before local midnight. Missing syncs can leave gaps." + (metric == .energy ? " This is an activity estimate, not total daily energy use." : "")
        }
        if metric.nightly { return "Each night runs from local noon to the next noon. The graph labels the evening. Only the ring’s estimated light and deep minutes count. Afternoon blocks before 6 p.m. totaling up to an hour are kept separate when followed by a gap of at least two hours and two or more hours of overnight readings. Missing blocks can shorten the total. Unrecognized codes are not counted as awake." }
        if metric == .steps && days == 1 { return "Each point uses the larger of the live counter and imported steps so far." }
        if days > 1 && metric == .steps { return "Each day uses the larger of the last live counter and the sum of imported blocks. Missing days are excluded." }
        if daily { return "Each day shows its latest reading. Missing days are excluded from the average." }
        if metric.cumulative { return "Each reading shows the ring’s running total at sync time." }
        return "The chart follows individual readings. The average weights all samples equally."
    }

    private func summary(_ data: [Sample]) -> some View {
        let values = data.map(\.value)
        let average = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return VStack(alignment: .leading, spacing: 12) {
            if days == 1 && metric.cumulative {
                if let first = data.first, let last = data.last {
                    LabeledContent("Chart range",value:"00:00 – 24:00")
                    let a = first.id.formatted(date:.omitted,time:.shortened)
                    let b = last.id.formatted(date:.omitted,time:.shortened)
                    LabeledContent(data.count == 1 ? "Reading" : "First and last readings",value:data.count == 1 ? a : a + " – " + b)
                        .font(.chartLabel).foregroundStyle(.secondary)
                }
            } else if data.count > 1 {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:12)) : AnyLayout(HStackLayout(spacing:8))
                layout {
                    summaryCell("Average", average)
                    if let low = values.min(), let high = values.max(), high > low {
                        summaryCell("High − low", high-low)
                    }
                }
            }
            if days > 1 && (metric == .steps || metric == .activity) {
                let target = metric == .activity ? activityGoal : goal
                let measured = metric.series(history.filter { $0.starter != true },count:days,end:anchor ?? Date()).values.compactMap { $0 }
                if !measured.isEmpty {
                    Text("Goal met on \(measured.filter { $0 >= target }.count) of \(measured.count) recorded days")
                        .font(.chartLabel).foregroundStyle(.white.opacity(0.93))
                }
            }
        }
    }

    private func summaryCell(_ label: String, _ number: Int) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.8))
            Text(metric.format(number, miles: miles)).font(.rowValue).monospacedDigit()
        }.frame(maxWidth: .infinity)
    }
}
